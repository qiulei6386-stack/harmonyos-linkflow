// These archived repros extract a fixed list of production methods into a VM.
// Extend just their dependency lists and in-memory platform doubles at load time.
// Keep the original scenarios, assertions, exit codes and archives intact.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { registerHooks } from 'node:module';

const round4 = new URL('./2026-12-18-round4/round4-repro/recovery-integration.mjs', import.meta.url).href;
const round7 = new URL('./2026-12-18-round7/stale-review/stale-reattach.mjs', import.meta.url).href;
function inject(source, anchor, replacement) {
  assert.equal(source.split(anchor).length, 2, 'Expected one fixture anchor: ' + anchor);
  return source.replace(anchor, () => replacement);
}

registerHooks({
  load(url, context, nextLoad) {
    const result = nextLoad(url, context);
    if (url !== round4 && url !== round7) return result;
    let source = Buffer.from(result.source).toString('utf8');
    if (url === round4) {
      const models = readFileSync(new URL('../../app/entry/src/main/ets/common/ProbeModels.ets', import.meta.url), 'utf8');
      const ttl = models.match(/^export const TUNNEL_REBUILD_MARKER_TTL_MS: number = (\d+);/m);
      assert.ok(ttl, 'Missing production rebuild deadline');
      source = inject(source, 'const ctx = {', 'const ctx = { TUNNEL_REBUILD_MARKER_TTL_MS: ' + ttl[1] + ',');
      source = inject(source, "['reconcile']", "['hasOwnerConflict', 'isPausedOfflineRebuild', 'isSameGenerationRebuildInFlight', 'terminalRecoveryCode', 'reconcile']");
      // The extension now asks VpnConfigRules for the checks this fixture already doubles under ProfileConfigManager.
      source = inject(source, 'VpnConfigRules: {', 'VpnConfigRules: { validateMtuAlignment: () => ({valid: true}), validateIpv6Alignment: () => ({valid: true}),');
      // The extension reads the durable session intent before each recovery action.
      source = inject(source, "'ensureRecoveryExecutor',", "'recoveryIntentMatches', 'persistPausedRebuild', 'finishCancelledRebuild', 'releaseEndedSession', 'cancelScreenOffIdleCooldown', 'unregisterPowerAndThermalObservers', 'unregisterNetworkObserver', 'shareNetworkResolvers', 'syncRuntimePreferencesFromBridge', 'ensureRecoveryExecutor',");
      source = inject(source, "'executeAutoRecovery'", "'executeAutoRecovery', 'executeAutoRecoveryOnce'");
      source = inject(source, 'const bridge = {', `const bridge = {
        loadRuntimePreferences: () => null,
        loadUiControlState: () => ({ generation: extGen, requestId: 'test', desiredAction: 'START', authorizationGranted: true }),`);
      source = inject(source, "'buildBaseSnapshot',", "'currentRebuildMarker', 'persistRebuildMarkerBeforeTeardown', 'buildBaseSnapshot',");
      source = inject(source, 'snap = structuredClone(s);', 'snap = structuredClone(s); return true;');
      // Which node a session uses is asked in one place now, since its core may have gone on with a backup.
      source = inject(source, "'beginExternalAppVerificationBaseline',", "'sessionNode', 'sessionProfileId', 'beginExternalAppVerificationBaseline',");
      // Round 4 models a pre-authorized live session. Bind its mock request to this grant only.
      source = inject(source, 'const ctx = {', `const ctx = {
        PrivacyConsent: { isCurrent: (_context, grant) => grant === 'round4-consent' },`);
      source = inject(source, 'activeRequest: {enableSingBoxCore:', "activeRequest: {privacyGrant: 'round4-consent', enableSingBoxCore:");
      // The fixture starts connected. A live session now holds its consumed configuration in RAM.
      source = inject(source, 'vpnConnection: oldHandle,', "autoReconnectEnabled:true, activeSingBoxConfigJson: '{}', screenOffIdleTimerId: -1, powerEventSubscriber: null, netConn: null, vpnConnection: oldHandle,");
    } else {
      // SYNC_METRICS now runs in processSingleUiRuntimeCommand. Wire the same
      // real sender/receiver and replay guards as the current extension.
      const extension = readFileSync(new URL('../../app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets', import.meta.url), 'utf8');
      const limit = extension.match(/^const MAX_HANDLED_ONESHOT_KEYS: number = (\d+);/m);
      assert.ok(limit, 'Missing production command history limit');
      source = inject(source, 'function extract(file, names) {', `
        const deps = { ...models, VpnStateReconciler, ...(await load('common/RuntimeCommandQueue')),
                       MAX_HANDLED_ONESHOT_KEYS: ${limit[1]} }
        function extract(file, names) {`);
      source = inject(source, '...Object.keys(models)', '...Object.keys(deps)');
      source = inject(source, '...Object.values(models)', '...Object.values(deps)');
      // A lost session is now also put on record; the fixture has no tracker, so that part does nothing.
      source = inject(source, "'reconcileIntoStateMachine',", "'reconcileIntoStateMachine', 'recordVpnLoss',");
      source = inject(source, "'getBridge', 'readSnapshot',", "'getBridge', 'invalidateOsVpnCheckCache', 'readSnapshot',");
      // The live fixture now needs the same extension to respond to the UI.
      // All stale fixtures stay silent. Silent recent records are covered in p0.
      source = inject(source, 'maybeRequestMetricsSync: noop', `maybeRequestMetricsSync() {
        if (scenario === 'recent-start-vpn-visible') ext.updatedAtMs = Date.now()
      }`);
      source = inject(source, "['sendRuntimeCommand']", "['ensureUiInstanceId', 'sendRuntimeCommandDetailed', 'sendRuntimeCommand']");
      source = inject(source, "['handleUiRuntimeCommand']", `[
        'handleUiRuntimeCommand', 'handleCriticalCommandQueue', 'processSingleUiRuntimeCommand',
        'recordOneShotCommandHandled', 'recordCommandReceipt']`);
      source = inject(source, 'lastHandledCmdSeq: 0,', `lastHandledCmdSeq: 0,
        lastHandledCmdAction: '', lastHandledUiInstanceId: '', lastHandledCmdUpdatedAtMs: 0,
        handledOneShotCmdKeys: [], recentCommandReceipts: [],
        syncRuntimePreferencesFromBridge() { return false },`);
      source = inject(source, 'cmdSeq: 0, activeExtensionGeneration: 5,', "cmdSeq: 0, uiInstanceId: '', activeExtensionGeneration: 5,");
      source = inject(source, 'loadUiRuntimeCommand() { return saved }', `loadUiRuntimeCommand() { return saved },
        loadCriticalCommandQueue() { return { schemaVersion: 1, generation: 5, entries: [], updatedAtMs: 0 } }`);
    }
    return { ...result, source };
  }
});
