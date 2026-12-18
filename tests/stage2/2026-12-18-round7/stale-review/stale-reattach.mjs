// Cold reattach reproduction for 68041fd. Only use with a trusted local source tree.
// node --disable-warning=ExperimentalWarning stale-reattach.mjs /path/to/repo [--verify]
import { strict as assert } from 'node:assert'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { stripTypeScriptTypes } from 'node:module'
const root = resolve(process.argv[2] ?? '.', 'app/entry/src/main/ets')
const read = name => readFileSync(resolve(root, name + '.ets'), 'utf8')

// Use real ArkTS pure modules, in memory. Rewrite internal imports to local data: modules.
const cache = new Map()
function asModule(name) {
  if (cache.has(name)) return cache.get(name)
  const text = stripTypeScriptTypes(read(name), { mode: 'transform' })
    .replace(/from\s+['"](\.[^'"]+)['"]/g, (_, rel) =>
      'from "' + asModule(resolve(root, name, '..', rel)) + '"')
  const url = 'data:text/javascript;base64,' + Buffer.from(text).toString('base64')
  cache.set(name, url)
  return url
}
const load = name => import(asModule(resolve(root, name)))
const models = await load('common/ProbeModels')
const { VpnStateReconciler } = await load('common/VpnStateReconciler')
const { ActiveScopeReceiptTracker } = await load('core/ActiveScopeReceiptTracker')
const { ConnectionStateMachine } = await load('core/ConnectionStateMachine')
const { ReconnectPolicy } = await load('core/ReconnectPolicy')
const { HomeConnectionUiPolicy } = await load('core/HomeConnectionUiPolicy')
const { ClientFormatters } = await load('ui/ThemeTokens')

// Extract core methods. Platform I/O, telemetry, timers and notifications are doubles.
function extract(file, names) {
  const lines = read(file).split('\n')
  const body = names.map(name => {
    const start = lines.findIndex(s => /^  (public|private) (async )?/.test(s) && s.includes(' ' + name + '('))
    const end = lines.indexOf('  }', start + 1)
    assert.ok(start >= 0 && end > start, file + '/' + name)
    return lines.slice(start, end + 1).join('\n')
  }).join('\n')
  const js = stripTypeScriptTypes('class Methods {\n' + body + '\n}', { mode: 'transform' })
  return Function(...Object.keys(models), '"use strict";' + js + '\nreturn Methods;')(...Object.values(models))
}
const Service = extract('services/SystemProbeService', [
  'getBridge', 'readSnapshot', 'refreshSnapshotWithSystemCheck'
])
const Controller = extract('core/ConnectionController', [
  'syncObservedExtensionGeneration', 'reattachFromRuntimeIfActive', 'reconcileIntoStateMachine',
  'reverifyPendingStopNow', 'syncStateFromRuntime'
])
const noop = () => {}
async function run(scenario, check, ageMs, ended = false) {
  // Synthetic identifiers, timing and state. No device files or network access.
  const base = {
    generation: 5, requestId: 'client_synthetic_session', updatedAtMs: Date.now() - ageMs,
    activeSplitMode: 'ALLOW_LIST'
  }
  const ui = {
    ...models.createDefaultUiControlState(), ...base, desiredAction: 'START',
    phase: 'REQUESTING_AUTH', connectionStateMirror: 'CONNECTING', authorizationGranted: true
  }
  const ext = {
    ...models.createDefaultExtensionSnapshot(), ...base,
    lifecycleState: ended ? 'DESTROYED' : 'ACTIVE', phase: ended ? 'IDLE' : 'TUN_PROBE_ACTIVE',
    connectionStateMirror: ended ? 'DISCONNECTED' : 'CONNECTED',
    extensionAlive: !ended, coreRunning: !ended, dataPlaneAttached: !ended, tunFd: ended ? -1 : 27,
    appliedSplitCount: 1, appliedRoutingPolicy: 'overseas_proxy', appliedScopeFingerprint: 'synthetic'
  }
  let osCalls = 0
  const service = Object.assign(new Service(), {
    lastOsVpnCheck: 'UNAVAILABLE',
    bridge: {
      loadUiControlState: () => ui, loadExtensionSnapshot: () => ext, getIoStats: noop,
      loadReconciledSnapshot: os => VpnStateReconciler.reconcile(ui, ext, os)
    },
    checkSystemVpnActive: async () => { ++osCalls; return check }
  })
  const controller = Object.assign(new Controller(), {
    probeService: service, stateMachine: new ConnectionStateMachine(),
    activeScopeTracker: new ActiveScopeReceiptTracker(), reconnectPolicy: new ReconnectPolicy(5, 1500, 60000),
    activeExtensionGeneration: 0, activeStage2Mode: false, lastDryRun: true, disposed: false,
    activeCtrlGeneration: 0, recoveryInProgress: false, outageStartedMs: 0, activeRequestId: '',
    connectWatchdog: { cancel: noop }, retryScheduler: { clearProcessedErrors: noop, cancel: noop },
    ingestExtensionMetrics: noop, telemetry: { recordConnected: noop, updateIoStats: noop },
    pushNotificationUpdate: noop, absorbSystemMarkers: noop, maybeRequestMetricsSync: noop
  })
  // Index.aboutToAppear + Index.onPageShow + Index.refreshWithOsCheck, connection path only.
  const initial = controller.reattachFromRuntimeIfActive().state
  controller.syncStateFromRuntime()
  controller.reattachFromRuntimeIfActive()
  const refreshed = await service.refreshSnapshotWithSystemCheck()
  await controller.reverifyPendingStopNow()
  const state = controller.syncStateFromRuntime().state
  const receipt = controller.activeScopeTracker.compareWithDraft(state, {
    candidateScopeFingerprint: 'synthetic', mode: 'ALLOW_LIST', routingPolicy: 'overseas_proxy'
  }, false)
  return {
    scenario, ageMs, osCalls, osResult: osCalls ? check : null, initial,
    reconciled: refreshed.connectionStateMirror, state, title: ClientFormatters.stateDisplayTitle(state),
    action: HomeConnectionUiPolicy.resolvePrimaryButton(state, 2, true, false).subtitleText,
    activeReceipt: receipt.hasReceipt, badge: receipt.pendingStatusBadgeZh
  }
}
const cases = [
  await run('persisted-start-no-vpn', 'NO_VPN', 900000),
  await run('persisted-start-unknown', 'UNAVAILABLE', 900000),
  await run('persisted-start-vpn-visible', 'VPN_STILL_ACTIVE', 900000),
  await run('recent-start-vpn-visible', 'VPN_STILL_ACTIVE', 100),
  await run('destroyed', 'NO_VPN', 900000, true)
]
// Independent case: the UI process restarts, while the same extension stays alive.
const Sender = extract('core/ConnectionController', ['sendRuntimeCommand'])
const Receiver = extract('vpn/LinkFlowVpnExtensionAbility', ['handleUiRuntimeCommand'])
function sequenceCase() {
  let saved = null
  let received = 0
  const bridge = {
    saveUiRuntimeCommand(cmd) { saved = cmd; return true },
    loadUiRuntimeCommand() { return saved }
  }
  const ext = Object.assign(new Receiver(), {
    bridge, coreRunning: true, destroying: false, activeGeneration: 5, lastHandledCmdSeq: 0,
    captureAndPersistCoreMetrics() { received++ }
  })
  const sender = () => Object.assign(new Sender(), {
    cmdSeq: 0, activeExtensionGeneration: 5, probeService: { getBridge: () => bridge }
  })
  function sync(ctrl) {
    const before = received
    ctrl.sendRuntimeCommand('SYNC_METRICS', '', '', 0, true)
    ext.handleUiRuntimeCommand()
    return received > before
  }
  const first = sender()
  const original = Array.from({ length: 3 }, () => sync(first))
  const replacement = sender()
  const afterUiRestart = Array.from({ length: 4 }, () => sync(replacement))
  return { original, afterUiRestart }
}
const seq = sequenceCase()
console.log(JSON.stringify({cases, sequence: seq}, null, 2))
assert.deepEqual(seq.original, [true, true, true])
const [missing, unavailable, visible, recent, destroyed] = cases
assert.equal(recent.state, 'CONNECTED')
assert.equal(destroyed.state, 'DISCONNECTED')
assert.equal(destroyed.activeReceipt, false)
assert.ok(missing.osCalls > 0)
if (process.argv.includes('--verify')) {
  assert.notEqual(missing.state, 'CONNECTED', 'NO_VPN left a stale connection')
  assert.equal(missing.activeReceipt, false, 'NO_VPN left a stale receipt')
  assert.notEqual(missing.initial, 'CONNECTED', 'stale session briefly reported as connected')
  assert.equal(seq.afterUiRestart[0], true, 'first SYNC_METRICS after UI restart was ignored')
} else {
  assert.deepEqual(seq.afterUiRestart, [false, false, false, true])
  for (const old of [missing, unavailable, visible]) {
    assert.equal(old.initial, 'CONNECTED')
    assert.equal(old.state, 'CONNECTED')
    assert.equal(old.activeReceipt, true)
  }
}
