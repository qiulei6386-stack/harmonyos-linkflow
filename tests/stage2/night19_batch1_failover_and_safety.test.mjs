// Night19 Batch 1 regression & reproduction suite:
// 1. Item 7 real-device toggle bug & candidate invariants (disabled when no distinct backup,
//    no self-selection, inline card guidance + entry, write-failure rollback & Toggle resync,
//    node delete / primary-only / last-remove consistency, a11y, 3 locales, warnings != success).
// 2. Risk 1: ProfileSwitchCoordinator / Index.switchProfileWithRollback / startFailoverTargetFromIdle
//    cancellation across every await & side effect (disconnect, revoke, disable, pin, manual C,
//    new session), scoped cleanup of only the unfinished attempt, and honest handling when
//    rollback selectProfile(A) fails to persist.
// 3. Risk 2: Automatic failover preserves active running session blueprint (verified scope receipt,
//    dedicated node X, domain exceptions, DNS, MTU, rule pack version) without silently applying
//    pending draft Y; pauses with explanation when active context cannot be verified; never expands
//    scope, switches to ALL_APPS, or falls back to direct.
// 4. Risk 3: LinkFlowVpnExtensionAbility.persistReceiptsSnapshotWhenNotRunning preserves ERROR /
//    RETRYING / core-exit snapshots on late accepted/rejected receipts and never lets an old
//    session overwrite a newer session.
// 5. Risk 4: Retained session context (lastProfile / lastTunConfig / lastExtraOutbounds) cleared
//    after manual stop, force-stop cold start, revocation, and node deletion while preserved for
//    controlled rebuild; empty selection never resurrects old connection and updates desktop card;
//    option-based backup restore keeps UI/runtime in sync and retains pending-effect notices across
//    CONNECTING, RETRYING, and CONNECTED.
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

let tmpDir = '';
let ProbeModels;
let FailoverMod;
let SwitchCoordMod;
let LocaleMod;
let RuntimeQueueMod;
let StateMachineMod;
let ReconnectPolicyMod;
let RetrySchedulerMod;
let RebuildGateMod;
let WidgetMod;
let AppSettingsMod;
let BackupMod;
let ExtensionClass;
let BridgeClass;
let ControllerClass;
let IndexFailoverClass;
let IndexRestoreClass;

class MemoryStorage {
  constructor() {
    this.map = new Map();
    this.failWrites = false;
  }
  readText(key) {
    return this.map.has(key) ? this.map.get(key) : null;
  }
  writeTextAtomic(key, value) {
    if (this.failWrites) {
      return false;
    }
    this.map.set(key, value);
    return true;
  }
  deleteKey(key) {
    this.map.delete(key);
    return true;
  }
}

function transpileClosure(entryRel, outRoot, done) {
  const queue = [entryRel];
  while (queue.length > 0) {
    const rel = queue.pop();
    if (done.has(rel)) {
      continue;
    }
    done.add(rel);
    const raw = fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
    const stripped = stripTypeScriptTypes(raw, { mode: 'transform' });
    const rewritten = stripped.replace(/from\s+(['"])(\.[^'"]+)\1/g, (_m, q, spec) => {
      const target = `${path.posix.normalize(path.posix.join(path.posix.dirname(rel), spec))}.ets`;
      queue.push(target);
      return `from ${q}${spec}.mjs${q}`;
    });
    const outPath = path.join(outRoot, rel.replace(/\.ets$/, '.mjs'));
    fs.mkdirSync(path.dirname(outPath), { recursive: true });
    fs.writeFileSync(outPath, rewritten, 'utf8');
  }
}

function extractMethods(relPath, methodNames, globals = {}) {
  const src = fs.readFileSync(path.join(ETS_ROOT, relPath), 'utf8');
  const snippets = [];
  for (const name of methodNames) {
    const re = new RegExp(`(?:^|\\n)\\s*(?:public|private|protected)?\\s*(?:static\\s+)?(?:async\\s+)?${name}(?:<[^>]+>)?\\s*\\(`);
    const match = re.exec(src);
    if (!match) {
      throw new Error(`Method ${name} not found in ${relPath}`);
    }
    const parenStart = src.indexOf('(', match.index + match[0].length - 1);
    let parenDepth = 0;
    let inStr = null;
    let inLineComment = false;
    let inBlockComment = false;
    let afterParams = -1;
    for (let i = parenStart; i < src.length; i++) {
      const ch = src[i];
      const next = src[i + 1];
      if (inLineComment) { if (ch === '\n') inLineComment = false; continue; }
      if (inBlockComment) { if (ch === '*' && next === '/') { inBlockComment = false; i++; } continue; }
      if (inStr) { if (ch === '\\') { i++; continue; } if (ch === inStr) inStr = null; continue; }
      if (ch === '/' && next === '/') { inLineComment = true; i++; continue; }
      if (ch === '/' && next === '*') { inBlockComment = true; i++; continue; }
      if (ch === "'" || ch === '"' || ch === '`') { inStr = ch; continue; }
      if (ch === '(') parenDepth++;
      else if (ch === ')') {
        parenDepth--;
        if (parenDepth === 0) { afterParams = i + 1; break; }
      }
    }
    const braceStart = src.indexOf('{', afterParams);
    let depth = 0;
    inStr = null;
    inLineComment = false;
    inBlockComment = false;
    let endIdx = -1;
    for (let i = braceStart; i < src.length; i++) {
      const ch = src[i];
      const next = src[i + 1];
      if (inLineComment) { if (ch === '\n') inLineComment = false; continue; }
      if (inBlockComment) { if (ch === '*' && next === '/') { inBlockComment = false; i++; } continue; }
      if (inStr) { if (ch === '\\') { i++; continue; } if (ch === inStr) inStr = null; continue; }
      if (ch === '/' && next === '/') { inLineComment = true; i++; continue; }
      if (ch === '/' && next === '*') { inBlockComment = true; i++; continue; }
      if (ch === "'" || ch === '"' || ch === '`') { inStr = ch; continue; }
      if (ch === '{') depth++;
      else if (ch === '}') {
        depth--;
        if (depth === 0) { endIdx = i; break; }
      }
    }
    if (endIdx < 0) {
      throw new Error(`Unclosed method ${name} in ${relPath}`);
    }
    snippets.push(src.slice(match.index, endIdx + 1));
  }
  const tsClass = `class Harness {\n${snippets.join('\n\n')}\n}`;
  const jsClass = stripTypeScriptTypes(tsClass, { mode: 'transform' });
  const argNames = Object.keys(globals);
  const argVals = Object.values(globals);
  const factory = new Function(...argNames, `${jsClass}\nreturn Harness;`);
  return factory(...argVals);
}

function readEts(rel) {
  return fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
}

function createNodeCryptoProvider() {
  return {
    isAvailable: () => true,
    randomBytes: (len) => new Uint8Array(crypto.randomBytes(len)),
    sha256Hex: (data) => crypto.createHash('sha256').update(Buffer.from(data)).digest('hex'),
    pbkdf2Sha256: (passphrase, salt, iterations, keyLen) =>
      new Uint8Array(crypto.pbkdf2Sync(passphrase, Buffer.from(salt), iterations, keyLen, 'sha256')),
    aes256GcmEncrypt: (key, iv, plaintext, aad) => {
      const cipher = crypto.createCipheriv('aes-256-gcm', Buffer.from(key), Buffer.from(iv));
      cipher.setAAD(Buffer.from(aad));
      const enc = Buffer.concat([cipher.update(Buffer.from(plaintext)), cipher.final()]);
      const tag = cipher.getAuthTag();
      return { ciphertext: new Uint8Array(enc), authTag: new Uint8Array(tag) };
    },
    aes256GcmDecrypt: (key, iv, ciphertext, authTag, aad) => {
      try {
        const decipher = crypto.createDecipheriv('aes-256-gcm', Buffer.from(key), Buffer.from(iv));
        decipher.setAAD(Buffer.from(aad));
        decipher.setAuthTag(Buffer.from(authTag));
        const dec = Buffer.concat([decipher.update(Buffer.from(ciphertext)), decipher.final()]);
        return new Uint8Array(dec);
      } catch (_err) {
        return null;
      }
    }
  };
}

function createDiskBridge() {
  const files = new Map();
  const b = new BridgeClass();
  b.getCriticalCommandQueuePath = () => '/virtual/ui_runtime_cmd_queue.json';
  b.getExtensionSnapshotPath = () => '/virtual/extension_snapshot.json';
  b.getUiCommandPath = () => '/virtual/ui_runtime_command.json';
  b.readTextSafe = (p) => (files.has(p) ? files.get(p) : null);
  b.writeAtomicText = (p, text) => {
    files.set(p, text);
    return true;
  };
  b.saveExtensionSnapshot = (snap) => b.writeAtomicText(b.getExtensionSnapshotPath(), JSON.stringify(snap));
  b._files = files;
  return b;
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-night19-b1-'));
  const done = new Set();
  for (const rel of [
    'common/ProbeModels.ets',
    'common/RuntimeCommandQueue.ets',
    'common/VpnStateReconciler.ets',
    'core/NodeFailoverPolicy.ets',
    'core/ProfileSwitchCoordinator.ets',
    'core/LocaleManager.ets',
    'core/ConnectionStateMachine.ets',
    'core/ReconnectPolicy.ets',
    'core/RetryScheduler.ets',
    'core/RebuildGateCoordinator.ets',
    'core/WidgetAndLiveViewAdapter.ets',
    'core/AppSettingsStore.ets',
    'core/EncryptedBackupService.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets'
  ]) {
    transpileClosure(rel, tmpDir, done);
  }
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  ProbeModels = await load('common/ProbeModels.mjs');
  RuntimeQueueMod = await load('common/RuntimeCommandQueue.mjs');
  FailoverMod = await load('core/NodeFailoverPolicy.mjs');
  SwitchCoordMod = await load('core/ProfileSwitchCoordinator.mjs');
  LocaleMod = await load('core/LocaleManager.mjs');
  StateMachineMod = await load('core/ConnectionStateMachine.mjs');
  ReconnectPolicyMod = await load('core/ReconnectPolicy.mjs');
  RetrySchedulerMod = await load('core/RetryScheduler.mjs');
  RebuildGateMod = await load('core/RebuildGateCoordinator.mjs');
  WidgetMod = await load('core/WidgetAndLiveViewAdapter.mjs');
  AppSettingsMod = await load('core/AppSettingsStore.mjs');
  BackupMod = await load('core/EncryptedBackupService.mjs');
  const ProfileCfgMod = await load('core/ProfileConfigManager.mjs');
  const VpnReconcilerMod = await load('common/VpnStateReconciler.mjs');

  BridgeClass = extractMethods(
    'common/ProbeBridge.ets',
    [
      'loadCriticalCommandQueue',
      'enqueueCriticalCommand',
      'reclaimAckedCriticalCommandsFromUi',
      'saveUiRuntimeCommandDetailed',
      'saveUiRuntimeCommand',
      'loadUiRuntimeCommand',
      'loadExtensionSnapshot'
    ],
    {
      RuntimeCommandQueue: RuntimeQueueMod.RuntimeCommandQueue,
      createDefaultExtensionSnapshot: ProbeModels.createDefaultExtensionSnapshot
    }
  );

  ExtensionClass = extractMethods(
    'vpn/LinkFlowVpnExtensionAbility.ets',
    [
      'buildBaseSnapshot',
      'buildReceiptFingerprint',
      'persistReceiptsSnapshotWhenNotRunning',
      'handleCriticalCommandQueue',
      'processSingleUiRuntimeCommand',
      'recordOneShotCommandHandled',
      'recordCommandReceipt'
    ],
    {
      ConnectionState: ProbeModels.ConnectionState,
      ExtensionLifecycleState: ProbeModels.ExtensionLifecycleState,
      Stage1ProbePhase: ProbeModels.Stage1ProbePhase,
      VpnDestroyResult: ProbeModels.VpnDestroyResult,
      VPN_EVENT_CODE_RECOVERY: 3006,
      VPN_EVENT_CODE_ERROR: 3005,
      RuntimeCommandQueue: RuntimeQueueMod.RuntimeCommandQueue,
      NativeCoreAdapter: { notifyNetworkChange: () => ({ ok: true, detail: 'ok' }) },
      MAX_HANDLED_ONESHOT_KEYS: 64
    }
  );

  ControllerClass = extractMethods(
    'core/ConnectionController.ets',
    [
      'enqueueOp',
      'isAutoReconnectEnabled',
      'isManuallyStoppedOrRevoked',
      'clearControlledRebuildStop',
      'isMatchingControlledRebuildStop',
      'hasActiveReconnectContext',
      'hasPendingConfirmedRebuild',
      'stopSession',
      'safeResetUnverifiedSession',
      'handleNotificationAction',
      'setAutoReconnectEnabled',
      'stopSessionInternal',
      'handleStopVerifyOutcome',
      'promptManualReconnectMissingContext',
      'buildRebuildPreStartGuards',
      'requestConfirmedRebuild',
      'launchConfirmedRebuildIfStillValid',
      'launchConfirmedRebuildInternal',
      'reconcileIntoStateMachine',
      'recordVpnLoss',
      'startStage2SessionInternal',
      'getActiveSessionProfileId',
      'getActiveSessionExtraProfileIds'
    ].concat(
      readEts('core/ConnectionController.ets').includes('clearRetainedSessionContext(')
        ? ['clearRetainedSessionContext', 'clearRetainedSessionContextForDeletedProfiles']
        : []
    ),
    {
      ConnectionState: ProbeModels.ConnectionState,
      DesiredVpnAction: ProbeModels.DesiredVpnAction,
      ExtensionLifecycleState: ProbeModels.ExtensionLifecycleState,
      SplitTunnelMode: ProbeModels.SplitTunnelMode,
      Stage1ProbePhase: ProbeModels.Stage1ProbePhase,
      SystemVpnActiveCheck: ProbeModels.SystemVpnActiveCheck,
      VpnDestroyResult: ProbeModels.VpnDestroyResult,
      RebuildGateCoordinator: RebuildGateMod.RebuildGateCoordinator,
      VpnStateReconciler: VpnReconcilerMod.VpnStateReconciler,
      CONNECT_WATCHDOG_TIMEOUT_MS: 45000,
      ProfileConfigManager: { isProfileConfigured: () => true }
    }
  );

  const indexSrc = readEts('pages/Index.ets');
  const failoverMethods = [
    'isConnectionStateBusyForProfileMutation',
    'switchProfileWithRollback',
    'startFailoverTargetFromIdle',
    'runAutomaticFailover',
    'refreshNodeFailoverLists',
    'refreshNodeFailoverView',
    'applyNodeFailoverSave'
  ];
  for (const optMethod of [
    'verifyFailoverPreservedBlueprint',
    'captureFailoverBlueprintIfVerified',
    'cancelActiveFailoverSwitch',
    'cancelActiveSmartNodeSelection',
    'isFailoverSwitchCancelled',
    'cleanupUnfinishedSwitchAttempt',
    'hasActiveClashRoutingGroup',
    'getActiveClashRoutingGroupRecord',
    'getActiveClashRoutingGroupName'
  ]) {
    if (indexSrc.includes(`${optMethod}(`)) {
      failoverMethods.push(optMethod);
    }
  }
  IndexFailoverClass = extractMethods('pages/Index.ets', failoverMethods, {
    ConnectionState: ProbeModels.ConnectionState,
    SplitTunnelMode: ProbeModels.SplitTunnelMode,
    ProfileSwitchCoordinator: SwitchCoordMod.ProfileSwitchCoordinator,
    ProfileConfigManager: ProfileCfgMod.ProfileConfigManager,
    NodeFailoverPolicy: FailoverMod.NodeFailoverPolicy,
    FAILOVER_MAX_CANDIDATES: FailoverMod.FAILOVER_MAX_CANDIDATES,
    LocaleManager: LocaleMod.LocaleManager
  });

  IndexRestoreClass = extractMethods(
    'pages/Index.ets',
    ['applySettingsSnapshotToRuntime', 'handleConfirmEncryptedRestore'],
    {
      ConnectionState: ProbeModels.ConnectionState,
      AppSettingsStore: AppSettingsMod.AppSettingsStore,
      EncryptedBackupService: BackupMod.EncryptedBackupService,
      EntryAbility: {
        applyThemePreference: () => {}
      }
    }
  );
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Batch 1A: Item 7 real-device toggle bug & candidate invariants', () => {
  it('blocks self-selection, disables toggle when no distinct usable backup exists, auto-disables on delete/primary-only, and rolls back cleanly on write failure', () => {
    const storage = new MemoryStorage();
    const store = new FailoverMod.NodeFailoverSettingsStore(storage);
    store.load();

    // Eligibility with empty list and with only current primary
    assert.equal(typeof FailoverMod.NodeFailoverPolicy.evaluateSwitchEligibility, 'function');
    const emptyElig = FailoverMod.NodeFailoverPolicy.evaluateSwitchEligibility(
      store.getSettings(),
      'node_a',
      ['node_a', 'node_b']
    );
    assert.equal(emptyElig.canEnable, false);
    assert.equal(emptyElig.reasonCode, 'NO_BACKUP_CANDIDATE');
    assert.equal(emptyElig.hasOtherNodesToAdd, true);

    // Cannot self-select current primary node
    const selfAdd = store.addCandidate('node_a', 'node_a');
    assert.equal(selfAdd.ok, false);
    assert.equal(selfAdd.errorCode, 'ERR_FAILOVER_CANNOT_ADD_CURRENT');
    assert.deepEqual(store.getSettings().candidateProfileIds, []);

    // Cannot enable when list only contains current primary
    assert.equal(store.addCandidate('node_b', 'node_a').ok, true);
    const onlySelfEnable = store.setEnabled(true, 'node_b', ['node_b']);
    assert.equal(onlySelfEnable.ok, false);
    assert.equal(onlySelfEnable.errorCode, 'ERR_FAILOVER_NEEDS_CANDIDATE');
    assert.equal(store.getSettings().enabled, false);

    // Enable with valid distinct backup, then switch primary to node_b (only primary left in backup list)
    assert.equal(store.setEnabled(true, 'node_a', ['node_a', 'node_b']).ok, true);
    assert.equal(store.getSettings().enabled, true);

    const syncedPrimaryOnly = store.reconcileWithAvailableProfiles(['node_b'], 'node_b');
    assert.equal(syncedPrimaryOnly.ok, true);
    assert.equal(syncedPrimaryOnly.settings.enabled, false, 'only current primary remaining must turn off and persist');
    const persistedAfterPrimaryOnly = new FailoverMod.NodeFailoverSettingsStore(storage).load();
    assert.equal(persistedAfterPrimaryOnly.enabled, false);

    // Re-add node_c, enable, then simulate write failure on disable / remove / pin
    assert.equal(store.addCandidate('node_c', 'node_b').ok, true);
    assert.equal(store.setEnabled(true, 'node_b', ['node_b', 'node_c']).ok, true);
    storage.failWrites = true;
    const failedDisable = store.setEnabled(false, 'node_b', ['node_b', 'node_c']);
    assert.equal(failedDisable.ok, false);
    assert.equal(failedDisable.errorCode, 'ERR_FAILOVER_PERSIST');
    assert.equal(failedDisable.settings.enabled, true, 'disk write failure must keep switch/memory equal to disk');
    const failedRemove = store.removeCandidate('node_c', 'node_b');
    assert.equal(failedRemove.ok, false);
    assert.equal(failedRemove.settings.enabled, true);
    assert.deepEqual(failedRemove.settings.candidateProfileIds, ['node_b', 'node_c']);
    storage.failWrites = false;

    // Removing last distinct backup disables and persists
    const removedLastDistinct = store.removeCandidate('node_c', 'node_b');
    assert.equal(removedLastDistinct.ok, true);
    assert.equal(removedLastDistinct.settings.enabled, false);
  });

  it('SettingsTabView disables failover switch when no distinct candidate exists, shows inline card guidance/entry, resyncs Toggle via revision, and never paints warnings as success', () => {
    const settingsSrc = readEts('ui/SettingsTabView.ets');
    const indexSrc = readEts('pages/Index.ets');
    assert.ok(settingsSrc.includes('failoverCanEnable'), 'SettingsTabView must gate Toggle with failoverCanEnable');
    assert.ok(settingsSrc.includes('failoverSwitchSyncRev'), 'SettingsTabView must resync native Toggle on rollback');
    assert.ok(settingsSrc.includes('failoverFeedbackText'), 'SettingsTabView must show failover warning inside the card');
    assert.ok(settingsSrc.includes('settingsFeedbackIsError'), 'Top feedback banner must distinguish warning/error from green success');
    assert.ok(settingsSrc.includes('onOpenProfilesTab'), 'Failover card must provide entry to add nodes when none exist');
    assert.ok(indexSrc.includes('failoverSwitchSyncRev'), 'Index must bump failoverSwitchSyncRev on failed/rejected failover save');

    // All 3 locales must have the new keys with zero unfilled placeholders
    for (const loc of ['zh-Hans', 'zh-Hant', 'en']) {
      const b = LocaleMod.LocaleManager.getBundle(loc);
      for (const k of [
        'failoverAddFirstHint',
        'failoverCannotAddCurrent',
        'failoverOpenProfilesToAdd',
        'failoverOnlyPrimaryHint',
        'failoverRollbackPersistPaused',
        'failoverContextUnverifiedPaused'
      ]) {
        assert.ok(typeof b[k] === 'string' && b[k].length > 0, `${loc}.${k} missing`);
      }
    }
  });
});

describe('Batch 1B (Risk 1): Cancellation across every await, scoped cleanup, and rollback persist failure', () => {
  it('ProfileSwitchCoordinator honours cancellation across disconnect/connect/rollback awaits, never overwrites C or reconnects A, and scopes cleanup', async () => {
    const scenarios = ['user_disconnected', 'auth_revoked', 'failover_disabled', 'failover_pinned', 'manual_select_C', 'new_session'];
    for (const reason of scenarios) {
      let selected = 'node_a';
      let state = ProbeModels.ConnectionState.CONNECTED;
      let cancelled = false;
      let connectCalls = [];
      let selectCalls = [];
      let disconnectCalls = 0;

      let resolveDisconnect;
      const disconnectPromise = new Promise((r) => { resolveDisconnect = r; });

      const outcomePromise = SwitchCoordMod.ProfileSwitchCoordinator.switchProfile('node_b', {
        getCurrentState: () => state,
        getSelectedProfileId: () => selected,
        validateCandidateProfile: () => ({ ok: true, errorMessage: '' }),
        selectProfile: (id) => {
          selectCalls.push(id);
          selected = id;
          return true;
        },
        disconnectCurrent: async () => {
          disconnectCalls += 1;
          await disconnectPromise;
          state = ProbeModels.ConnectionState.DISCONNECTED;
          return state;
        },
        connectProfile: async (id) => {
          connectCalls.push(id);
          state = ProbeModels.ConnectionState.CONNECTED;
          return { state, errorCode: '', errorMessage: '' };
        },
        isCancelled: () => cancelled,
        getCancelReason: () => reason
      });

      // Cancel while waiting for disconnect of A!
      cancelled = true;
      if (reason === 'manual_select_C') {
        selected = 'node_c';
      }
      resolveDisconnect();

      const out = await outcomePromise;
      assert.equal(out.ok, false, `${reason}: cancelled switch must not report ok`);
      assert.equal(out.cancelled, true, `${reason}: must mark cancelled=true`);
      assert.deepEqual(connectCalls, [], `${reason}: late callback must NEVER start B or reconnect A`);
      assert.deepEqual(selectCalls, [], `${reason}: late callback must NEVER select B or overwrite C`);
      if (reason === 'manual_select_C') {
        assert.equal(selected, 'node_c', 'manual selection C must remain intact');
      }
    }
  });

  it('when cancelled mid-connect of B after user manually started C, cleanup does NOT kill C and does NOT report success or restore A', async () => {
    let selected = 'node_a';
    let state = ProbeModels.ConnectionState.CONNECTED;
    let cancelled = false;
    let activeGen = 10;
    const stoppedGens = [];
    const selectCalls = [];
    const connectCalls = [];

    let resolveB;
    const bConnectGate = new Promise((r) => { resolveB = r; });

    const outcomePromise = SwitchCoordMod.ProfileSwitchCoordinator.switchProfile('node_b', {
      getCurrentState: () => state,
      getSelectedProfileId: () => selected,
      validateCandidateProfile: () => ({ ok: true, errorMessage: '' }),
      selectProfile: (id) => {
        selectCalls.push(id);
        selected = id;
        return true;
      },
      disconnectCurrent: async () => {
        state = ProbeModels.ConnectionState.DISCONNECTED;
        return state;
      },
      connectProfile: async (id) => {
        connectCalls.push(id);
        activeGen = 11; // B's attempt generation
        state = ProbeModels.ConnectionState.CONNECTING;
        await bConnectGate;
        return { state: ProbeModels.ConnectionState.CONNECTED, errorCode: '', errorMessage: '' };
      },
      cleanupAttempt: async () => {
        // Scoped cleanup only stops gen 11, NOT gen 12 (user's C)
        if (activeGen === 11) {
          stoppedGens.push(11);
        }
        return ProbeModels.ConnectionState.DISCONNECTED;
      },
      isCancelled: () => cancelled,
      getCancelReason: () => 'manual_select_C'
    });

    // Wait a microtask until B connect is awaiting
    await new Promise((r) => setTimeout(r, 10));
    assert.deepEqual(connectCalls, ['node_b']);

    // User picks C and starts gen 12 while B is still connecting!
    cancelled = true;
    selected = 'node_c';
    activeGen = 12;
    state = ProbeModels.ConnectionState.CONNECTED;
    resolveB();

    const out = await outcomePromise;
    assert.equal(out.ok, false);
    assert.equal(out.cancelled, true);
    assert.equal(selected, 'node_c', 'C must never be overwritten by A or B');
    assert.deepEqual(stoppedGens, [], 'cleanup must NEVER stop newer user session C (gen 12)');
    assert.deepEqual(connectCalls, ['node_b'], 'must NEVER reconnect A');
  });

  it('when B fails and restoring selection to A fails to persist, does NOT claim A is restored and reports rollbackSelectFailed', async () => {
    let selected = 'node_a';
    let state = ProbeModels.ConnectionState.CONNECTED;
    const connectCalls = [];

    const out = await SwitchCoordMod.ProfileSwitchCoordinator.switchProfile('node_b', {
      getCurrentState: () => state,
      getSelectedProfileId: () => selected,
      validateCandidateProfile: () => ({ ok: true, errorMessage: '' }),
      selectProfile: (id) => {
        if (id === 'node_a') {
          return false; // Rollback write to A FAILS!
        }
        selected = id;
        return true;
      },
      disconnectCurrent: async () => {
        state = ProbeModels.ConnectionState.DISCONNECTED;
        return state;
      },
      connectProfile: async (id) => {
        connectCalls.push(id);
        state = ProbeModels.ConnectionState.FAILED;
        return { state, errorCode: 'ERR_CONNECT_B', errorMessage: 'B unreachable' };
      }
    });

    assert.equal(out.ok, false);
    assert.equal(out.rolledBack, false);
    assert.equal(out.rollbackSelectFailed, true);
    assert.equal(out.errorCode, 'ERR_ROLLBACK_SELECT_PERSIST_FAILED');
    assert.equal(out.activeProfileId, 'node_b', 'must report actual persisted profile ID, not fake A');
    assert.deepEqual(connectCalls, ['node_b'], 'must not attempt to reconnect A when selectProfile(A) failed');
  });
});

describe('Batch 1C (Risk 2): Automatic failover preserves active session blueprint (dedicated node X) and never applies pending draft Y', () => {
  it('keeps active dedicated node X, domain exceptions, DNS, and MTU during A->B failover when draft was edited to Y, and pauses when active blueprint is unverified', async () => {
    const activeSplitRes = {
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      allowedApplications: ['com.huawei.hmos.browser'],
      blockedApplications: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: ['openai'],
      userDirectDomains: ['corp.cn'],
      userProxyDomains: ['active-only.example'],
      userDirectExactDomains: ['exact-direct.cn'],
      userProxyExactDomains: ['exact-proxy.example'],
      serviceNodeBindings: [{ serviceId: 'openai', profileId: 'node_x', outboundTag: 'proxy_node_x', dnsServerTag: 'dns-remote-x' }],
      valid: true,
      requiresScopeConfirmation: false,
      scopeExpansionConfirmed: true,
      candidateScopeFingerprint: 'fp_active_x',
      summaryText: '华为浏览器 · OpenAI->X'
    };
    const draftSplitRes = {
      ...activeSplitRes,
      userProxyDomains: ['draft-pending.example'],
      serviceNodeBindings: [{ serviceId: 'openai', profileId: 'node_y', outboundTag: 'proxy_node_y', dnsServerTag: 'dns-remote-y' }],
      candidateScopeFingerprint: 'fp_draft_y',
      summaryText: '华为浏览器 · OpenAI->Y'
    };
    const activeDns = {
      bootstrapServerIp: '223.5.5.5',
      remoteDnsServer: '1.1.1.1',
      remoteDnsType: 'tls',
      bypassPrivateCidrs: true
    };
    const profiles = new Map([
      ['node_a', { profileId: 'node_a', label: 'Node A', protocol: 'vless', server: '203.0.113.1', serverPort: 443, credential: 'u1' }],
      ['node_b', { profileId: 'node_b', label: 'Node B', protocol: 'vless', server: '203.0.113.2', serverPort: 443, credential: 'u2' }],
      ['node_x', { profileId: 'node_x', label: 'Node X', protocol: 'vless', server: '203.0.113.3', serverPort: 443, credential: 'u3' }],
      ['node_y', { profileId: 'node_y', label: 'Node Y', protocol: 'vless', server: '203.0.113.4', serverPort: 443, credential: 'u4' }]
    ]);

    const startedSessions = [];
    let selectedId = 'node_a';
    let ctrlState = ProbeModels.ConnectionState.CONNECTED;
    let ctrlGen = 20;
    const homeFeedbacks = [];

    const inst = new IndexFailoverClass();
    inst.connState = ctrlState;
    inst.isBusy = false;
    inst.isStoppingBusy = false;
    inst.isSwitchingProfile = false;
    inst.clashGroupsDoc = { schemaVersion: 1, activeSourceId: '', activeGroupId: '', sources: [] };
    inst.failoverSettings = { enabled: true, pinned: false, candidateProfileIds: ['node_b'] };
    inst.smartNodeCoordinator = { isRunning: () => false, cancel: () => {} };
    inst.settingsSnap = {
      mtu: 1320, // Pending draft MTU changed from active 1400 -> 1320
      lowPowerModeEnabled: true,
      autoReconnectOnNetworkSwitch: true,
      allowBackgroundRun: true
    };
    inst.appliedSplitSnapshot = { tag: 'active_snap_x' };
    inst.appliedSplitResolution = activeSplitRes;
    inst.activeRulePackContext = { packVersion: '2026.12.18', source: 'bundled', verifiedSha256: true };
    inst.activeServiceGroupsDoc = { packVersion: '2026.12.18', groups: [] };
    inst.activePrimaryProfileId = 'node_a';
    inst.serviceGroupsDoc = { packVersion: '2026.12.18', groups: [] };
    inst.rulePackManager = { getStatus: () => ({ activeVersion: '2026.12.18', source: 'bundled', verifiedSha256: true }) };
    inst.lastFailoverBlueprint = {
      receiptVerified: true,
      appliedScopeFingerprint: 'fp_active_x',
      splitResolution: activeSplitRes,
      appliedSplitSnapshot: { tag: 'active_snap_x' },
      dnsPolicy: activeDns,
      mtu: 1400,
      rulePackVersion: '2026.12.18',
      serviceGroupsVersion: '2026.12.18',
      dedicatedProfileIds: ['node_x']
    };
    inst.nodeFailoverPolicy = new FailoverMod.NodeFailoverPolicy((id) => profiles.has(id));
    inst.nodeFailoverPolicy.updateSettings({ enabled: true, candidateProfileIds: ['node_b'], pinned: false });
    inst.nodeFailoverPolicy.onUserStarted(1000);
    inst.probeService = { getSelfBundleName: () => 'com.linkflow.harmonyos.probe' };
    inst.splitStore = {
      // Draft store ALREADY saved node Y!
      resolveEffectiveSplitConfig: () => draftSplitRes,
      captureEditableSnapshot: () => ({ tag: 'draft_snap_y' })
    };
    inst.profileStore = {
      getSelectedProfileId: () => selectedId,
      getProfileMeta: (id) => (profiles.has(id) ? { profileId: id, name: profiles.get(id).label } : null),
      resolveProfileForConnect: (id) => profiles.has(id)
        ? { ok: true, profile: profiles.get(id), errorCode: '', errorMessage: '' }
        : { ok: false, profile: null, errorCode: 'ERR_MISSING', errorMessage: 'missing' },
      selectProfile: (id) => { selectedId = id; return true; },
      resolveExtraProfilesForRouting: (ids, primaryId) => {
        const entries = ids.filter((id) => id !== primaryId).map((id) => ({
          profileId: id,
          outboundTag: `proxy_${id}`,
          dnsServerTag: `dns_${id}`,
          profile: profiles.get(id)
        }));
        return { ok: true, entries, missingProfileIds: [], errorCode: '', errorMessage: '' };
      }
    };
    inst.resolveExtraOutboundsForSplit = (splitRes, primaryId) => {
      const ids = (splitRes.serviceNodeBindings || []).map((b) => b.profileId);
      return inst.profileStore.resolveExtraProfilesForRouting(ids, primaryId);
    };
    inst.controller = {
      getStateSnapshot: () => ({ state: ctrlState, generation: ctrlGen, errorCode: '', errorMessage: '' }),
      getActiveScopeReceipt: () => ({
        active: ctrlState === ProbeModels.ConnectionState.CONNECTED,
        generation: ctrlGen,
        requestId: 'req_20',
        appliedSplitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
        appliedSplitCount: 1,
        appliedTrustedApplications: ['com.huawei.hmos.browser'],
        appliedRoutingPolicy: 'overseas_proxy',
        appliedScopeFingerprint: 'fp_active_x',
        appliedScopeSummary: '华为浏览器 · OpenAI->X'
      }),
      getActiveSessionDnsPolicy: () => activeDns,
      getActiveSessionMtu: () => 1400,
      getActiveSessionExtraProfileIds: () => ['node_x'],
      bumpConfigRevision: () => {},
      stopSession: async () => {
        ctrlState = ProbeModels.ConnectionState.DISCONNECTED;
        return { state: ctrlState, generation: ctrlGen, errorCode: '', errorMessage: '' };
      },
      awaitSessionSettlement: async () => ({ state: ctrlState, generation: ctrlGen, errorCode: '', errorMessage: '' }),
      startFormalClientSession: async (profile, splitRes, dnsPolicy, mtu, _lp, _ar, _bg, extraEntries) => {
        ctrlGen += 1;
        startedSessions.push({
          primaryId: profile.profileId,
          splitFp: splitRes.candidateScopeFingerprint,
          proxyDomains: splitRes.userProxyDomains.slice(),
          dedicatedIds: (extraEntries || []).map((e) => e.profileId),
          dnsServer: dnsPolicy.remoteDnsServer,
          mtu
        });
        ctrlState = ProbeModels.ConnectionState.CONNECTED;
        return { state: ctrlState, generation: ctrlGen, errorCode: '', errorMessage: '' };
      }
    };
    inst.getLocalizedBundle = () => LocaleMod.LocaleManager.getBundle('zh-Hans');
    inst.profileNameOf = (id) => (profiles.has(id) ? profiles.get(id).label : '');
    inst.setHomeFeedback = (msg, isErr) => homeFeedbacks.push({ msg, isErr });
    inst.refreshProfilesView = () => {};
    inst.syncRuntimeAndRefreshUi = () => {};
    inst.buildCurrentRulePackContext = () => ({ packVersion: '2026.12.18', source: 'bundled', verifiedSha256: true });

    await inst.runAutomaticFailover('node_b', 'SWITCH_REPEATED_FAILURES');

    assert.equal(startedSessions.length, 1, 'failover should start B once');
    assert.equal(startedSessions[0].primaryId, 'node_b');
    assert.equal(startedSessions[0].splitFp, 'fp_active_x', 'MUST preserve active scope fp_active_x, NOT draft fp_draft_y');
    assert.deepEqual(startedSessions[0].dedicatedIds, ['node_x'], 'MUST keep active dedicated node X, NOT draft Y');
    assert.deepEqual(startedSessions[0].proxyDomains, ['active-only.example'], 'MUST keep active domain exceptions');
    assert.equal(startedSessions[0].dnsServer, '1.1.1.1', 'MUST preserve active DNS policy');
    assert.equal(startedSessions[0].mtu, 1400, 'MUST preserve active MTU instead of pending draft 1320');
    assert.equal(inst.appliedSplitResolution.candidateScopeFingerprint, 'fp_active_x', 'pending draft Y must stay unapplied');

    // Scenario B: unverified cold-reattached active context (no receipt / mismatched version) MUST PAUSE & NOT connect!
    startedSessions.length = 0;
    inst.lastFailoverBlueprint = null;
    inst.appliedSplitResolution = null;
    inst.appliedSplitSnapshot = null;
    inst.nodeFailoverPolicy.onManualSelect('node_b', 5000);
    await inst.runAutomaticFailover('node_a', 'SWITCH_REPEATED_FAILURES');
    assert.equal(startedSessions.length, 0, 'unverified active session context MUST pause failover and never apply draft');
    assert.equal(inst.nodeFailoverPolicy.getStatus(6000).autoStopped, true, 'failover must pause until user intervenes');
  });
});

describe('Batch 1D (Risk 3): LinkFlowVpnExtensionAbility.persistReceiptsSnapshotWhenNotRunning preserves ERROR/RETRYING and blocks stale gen overwrite', () => {
  function makeExt(bridge, gen, overrides = {}) {
    const ext = new ExtensionClass();
    ext.activeGeneration = gen;
    ext.activeRequestId = `req_${gen}`;
    ext.destroying = false;
    ext.coreRunning = false;
    ext.currentTunFd = 18;
    ext.currentTunMtu = 1400;
    ext.appliedAcceptIpv6 = false;
    ext.ipv6CoverageState = 'disabled_ipv4_only';
    ext.metricsSampleSeq = 2;
    ext.protectStatus = 'ok';
    ext.activeSplitMode = ProbeModels.SplitTunnelMode.ALLOW_LIST;
    ext.appliedSplitCount = 1;
    ext.appliedTrustedApplications = ['com.huawei.hmos.browser'];
    ext.appliedScopeFingerprint = 'fp_1';
    ext.appliedRoutingPolicy = 'overseas_proxy';
    ext.appliedScopeSummary = '华为浏览器';
    ext.appliedPrefsRevision = 1;
    ext.appliedPrefsUpdatedAtMs = 1000;
    ext.userLowPowerHint = false;
    ext.autoReconnectEnabled = true;
    ext.lastHandledUiInstanceId = '';
    ext.lastHandledCmdSeq = 0;
    ext.lastHandledCmdUpdatedAtMs = 0;
    ext.lastHandledCmdAction = '';
    ext.handledOneShotCmdKeys = [];
    ext.recentCommandReceipts = [];
    ext.lastCoreMetrics = { running: false, sessionId: 5, tunRxBytes: 0, tunTxBytes: 0 };
    ext.recoveryExecutor = null;
    ext.netCoalescer = { getStats: () => ({ networkEpoch: 2 }) };
    ext.buildRecoverySummary = () => ({
      episodeStage: 'TERMINAL_FAILURE',
      activeEpisodeId: 1,
      activeActionId: 3,
      activeNetworkEpoch: 2,
      totalFaults: 3,
      totalRecoveries: 0,
      rateLimitedCount: 0,
      lastTriggerReason: 'l4',
      lastFailureReason: 'ERR_RECOVERY_TERMINAL_L4'
    });
    ext.syncRuntimePreferencesFromBridge = () => false;
    ext.reevaluateExtensionPowerPolicy = () => {};
    ext.recordEvent = () => {};
    ext.publishedEvents = [];
    ext.publishStateEvent = (code, note) => ext.publishedEvents.push({ code, note });
    ext.saveExtensionSnapshot = (snap) => bridge.saveExtensionSnapshot(snap);
    ext.bridge = bridge;
    Object.assign(ext, overrides);
    return ext;
  }

  it('preserves ERROR / core-exit snapshot on late accepted or rejected critical receipts without rewriting to CONNECTING or clearing errors', () => {
    const bridge = createDiskBridge();
    const errorSnap = {
      ...ProbeModels.createDefaultExtensionSnapshot(),
      generation: 12,
      requestId: 'req_12',
      lifecycleState: ProbeModels.ExtensionLifecycleState.ERROR,
      phase: ProbeModels.Stage1ProbePhase.ERROR,
      connectionStateMirror: ProbeModels.ConnectionState.FAILED,
      dataPlaneAttached: false,
      coreRunning: false,
      tunFd: -1,
      lastErrorCode: -2005,
      coreErrorCode: 'ERR_RECOVERY_TERMINAL_L4',
      lastErrorMessage: 'L4 recovery exhausted after core exit',
      extensionAlive: true,
      updatedAtMs: 50000,
      note: 'core_exited_terminal'
    };
    bridge.saveExtensionSnapshot(errorSnap);

    // Enqueue both an accepted prefs command and a rejected recovery command while !coreRunning
    assert.equal(bridge.saveUiRuntimeCommandDetailed({
      seq: 1,
      uiInstanceId: 'ui_1',
      generation: 12,
      action: 'UPDATE_AUTO_RECONNECT',
      autoReconnectEnabled: false,
      prefsRevision: 2,
      updatedAtMs: 51000
    }).ok, true);
    assert.equal(bridge.saveUiRuntimeCommandDetailed({
      seq: 2,
      uiInstanceId: 'ui_1',
      generation: 12,
      action: 'RESET_NETWORK',
      updatedAtMs: 51100
    }).ok, true);

    const ext = makeExt(bridge, 12);
    ext.handleCriticalCommandQueue();

    const after = bridge.loadExtensionSnapshot();
    assert.equal(after.lifecycleState, ProbeModels.ExtensionLifecycleState.ERROR, 'must NOT overwrite ERROR to ACTIVE/CREATED');
    assert.equal(after.phase, ProbeModels.Stage1ProbePhase.ERROR, 'must preserve ERROR phase');
    assert.equal(after.connectionStateMirror, ProbeModels.ConnectionState.FAILED, 'must NOT rewrite FAILED to CONNECTING');
    assert.equal(after.lastErrorCode, -2005, 'must NOT clear lastErrorCode');
    assert.equal(after.coreErrorCode, 'ERR_RECOVERY_TERMINAL_L4', 'must NOT clear coreErrorCode');
    assert.equal(after.lastErrorMessage, 'L4 recovery exhausted after core exit', 'must NOT clear error message');
    assert.equal(after.coreRunning, false, 'must NOT mask core exit');
    assert.equal(after.updatedAtMs, 50000, 'must preserve ERROR timestamp to avoid duplicate controller error stamps');
    assert.equal(after.lastCommandReceipts.length, 2, 'receipts must still be persisted');
    assert.equal(after.lastCommandReceipts[0].outcome, 'accepted');
    assert.equal(after.lastCommandReceipts[1].outcome, 'rejected');
  });

  it('preserves RETRYING snapshot during L3 rebuild on late receipts and blocks old generation from overwriting a newer session', () => {
    const bridge = createDiskBridge();
    const retryingSnap = {
      ...ProbeModels.createDefaultExtensionSnapshot(),
      generation: 14,
      requestId: 'req_14',
      lifecycleState: ProbeModels.ExtensionLifecycleState.ERROR,
      phase: ProbeModels.Stage1ProbePhase.ERROR,
      connectionStateMirror: ProbeModels.ConnectionState.RETRYING,
      dataPlaneAttached: false,
      coreRunning: false,
      tunFd: -1,
      rebuildMarker: { generation: 14, operationId: 3, startedAtMs: 60000, deadlineAtMs: 105000 },
      extensionAlive: true,
      updatedAtMs: 60000,
      note: 'L3 TUN rebuild in flight'
    };
    bridge.saveExtensionSnapshot(retryingSnap);

    assert.equal(bridge.saveUiRuntimeCommandDetailed({
      seq: 1,
      uiInstanceId: 'ui_1',
      generation: 14,
      action: 'RESET_NETWORK',
      updatedAtMs: 61000
    }).ok, true);

    const ext14 = makeExt(bridge, 14, {
      rebuildingTunnel: true,
      buildRecoverySummary: () => ({ episodeStage: 'RECOVERY_IN_FLIGHT', activeEpisodeId: 1, activeActionId: 2, activeNetworkEpoch: 1 })
    });
    ext14.handleCriticalCommandQueue();

    const afterRetry = bridge.loadExtensionSnapshot();
    assert.equal(afterRetry.connectionStateMirror, ProbeModels.ConnectionState.RETRYING, 'must NOT rewrite RETRYING to CONNECTING');
    assert.equal(afterRetry.rebuildMarker?.operationId, 3, 'must keep active rebuildMarker intact');
    assert.equal(afterRetry.lastCommandReceipts.length, 1);

    // Newer session gen=15 starts and writes its snapshot + queue
    const gen15Snap = {
      ...ProbeModels.createDefaultExtensionSnapshot(),
      generation: 15,
      requestId: 'req_15',
      lifecycleState: ProbeModels.ExtensionLifecycleState.ACTIVE,
      phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
      connectionStateMirror: ProbeModels.ConnectionState.CONNECTED,
      coreRunning: true,
      dataPlaneAttached: true,
      tunFd: 77,
      extensionAlive: true,
      updatedAtMs: 70000,
      note: 'gen15_live'
    };
    bridge.saveExtensionSnapshot(gen15Snap);
    assert.equal(bridge.saveUiRuntimeCommandDetailed({
      seq: 1,
      uiInstanceId: 'ui_2',
      generation: 15,
      action: 'UPDATE_AUTO_RECONNECT',
      autoReconnectEnabled: true,
      updatedAtMs: 71000
    }).ok, true);

    // Dying old extension gen=14 wakes up on watcher event -> MUST NOT overwrite gen=15 or inject stale receipts!
    ext14.handleCriticalCommandQueue();
    const afterOld = bridge.loadExtensionSnapshot();
    assert.equal(afterOld.generation, 15, 'old session must NEVER overwrite newer session snapshot');
    assert.equal(afterOld.connectionStateMirror, ProbeModels.ConnectionState.CONNECTED);
    assert.equal(afterOld.note, 'gen15_live');
    assert.equal(afterOld.lastCommandReceipts.length, 0, 'old session must not pollute gen15 receipts');
  });
});

describe('Batch 1E (Risk 4): Retained context cleanup, desktop card empty-selection guard, and option-based backup restore across CONNECTING/RETRYING/CONNECTED', () => {
  function createControllerHarness(opts = {}) {
    const sm = new StateMachineMod.ConnectionStateMachine();
    const rp = new ReconnectPolicyMod.ReconnectPolicy();
    const gate = new RebuildGateMod.RebuildGateCoordinator();
    let uiCtrl = {
      desiredAction: ProbeModels.DesiredVpnAction.START,
      generation: 10,
      requestId: 'req_10',
      phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
      updatedAtMs: 1000
    };
    let extSnap = ProbeModels.createDefaultExtensionSnapshot();
    extSnap.generation = 10;
    extSnap.requestId = 'req_10';
    extSnap.extensionAlive = true;
    extSnap.lifecycleState = ProbeModels.ExtensionLifecycleState.ACTIVE;

    const ctrl = new ControllerClass();
    ctrl.opChain = Promise.resolve(sm.getSnapshot());
    ctrl.disposed = false;
    ctrl.stateMachine = sm;
    ctrl.reconnectPolicy = rp;
    ctrl.rebuildGate = gate;
    ctrl.stopVerifier = null;
    ctrl.reattachVerifier = null;
    ctrl.activeScopeTracker = { clear: () => {}, reconcileFromRuntime: () => {} };
    ctrl.rateTracker = { reset: () => {} };
    ctrl.trafficHistoryStore = { endActiveSession: () => {} };
    ctrl.notificationService = { cancelCard: async () => {} };
    ctrl.retryScheduler = new RetrySchedulerMod.RetryScheduler();
    ctrl.connectWatchdog = new RetrySchedulerMod.RetryScheduler();
    ctrl.telemetry = {
      recordMarker: () => {},
      recordDisconnect: () => {},
      recordReconnectAttempt: () => {},
      recordManualIntervention: () => {},
      recordAuthDenied: () => {},
      recordSessionAttempt: () => {},
      resetActiveSessionUptime: () => {}
    };
    ctrl.activeStage2Mode = true;
    ctrl.activeCtrlGeneration = 0;
    ctrl.activeExtensionGeneration = 10;
    ctrl.activeRequestId = 'req_10';
    ctrl.configRevision = 1;
    ctrl.manuallyStoppedOrRevoked = false;
    ctrl.controlledRebuildStopActive = false;
    ctrl.controlledRebuildStopGen = 0;
    ctrl.controlledRebuildStopReqId = '';
    ctrl.lastStopProbeSnapshot = null;
    ctrl.pendingStopReason = '';
    ctrl.recoveryInProgress = false;
    ctrl.outageStartedMs = 0;
    ctrl.autoReconnectEnabled = true;
    ctrl.lastFormalMode = true;
    ctrl.lastScopeExpansionConfirmed = true;
    ctrl.lastDefaultRoute = true;
    ctrl.lastDryRun = false;
    ctrl.lastSmartRouting = { routingPolicy: 'overseas_proxy', enabledServiceIds: [], userDirectDomains: [], userProxyDomains: [] };
    ctrl.lastConfirmedScopeFingerprint = 'fp_10';
    ctrl.lastRequestedScopeSummary = '华为浏览器';
    ctrl.lastExtraOutbounds = [{ profileId: 'p_extra', outboundTag: 'proxy_extra', dnsServerTag: 'dns_extra', profile: { profileId: 'p_extra' } }];
    ctrl.lastServiceNodeBindings = ['openai=p_extra'];
    ctrl.lastEnforceCatalogPresetBundlesOnly = false;
    ctrl.lastProfile = { profileId: 'p_main', label: 'Main', protocol: 'vless', server: '203.0.113.1', serverPort: 443, credential: 'u' };
    ctrl.lastDnsPolicy = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '8.8.8.8', remoteDnsType: 'tls', bypassPrivateCidrs: true };
    ctrl.lastTunConfig = { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: ['com.huawei.hmos.browser'] };
    ctrl.onStatePushHook = null;
    ctrl.pushNotificationUpdate = async () => {};
    ctrl.invalidateInFlightVerification = () => {};
    ctrl.clearPendingRecoveryCommand = () => {};
    ctrl.rearmExtensionCommonEvent = () => {};
    ctrl.ingestExtensionMetrics = () => {};
    ctrl.reconcilePendingRecoveryReceipt = () => {};
    ctrl.scheduleBoundedRetry = () => {};
    ctrl.syncObservedExtensionGeneration = () => {};
    ctrl.persistRuntimePreferencePatch = () => true;
    ctrl.sendRuntimeCommand = () => true;

    const g = sm.beginConnecting('req_10', 'connect', 1000);
    ctrl.activeCtrlGeneration = g;
    if (opts.startConnected !== false) {
      sm.confirmConnected(g, 42, true, true, 'connected', 1010);
      rp.onUserStartRequested();
      rp.onConnectedSucceeded();
    }

    let launchCount = 0;
    ctrl.probeService = {
      stopVpnProbe: async () => {
        uiCtrl = { desiredAction: ProbeModels.DesiredVpnAction.STOP, generation: 10, requestId: 'req_10', phase: ProbeModels.Stage1ProbePhase.IDLE, updatedAtMs: 2000 };
        extSnap.extensionAlive = false;
        extSnap.lifecycleState = ProbeModels.ExtensionLifecycleState.DESTROYED;
        return {
          generation: 10,
          requestId: 'req_10',
          phase: ProbeModels.Stage1ProbePhase.IDLE,
          osVpnCheck: ProbeModels.SystemVpnActiveCheck.NO_VPN,
          extensionAlive: false,
          tunFd: -1,
          note: 'stopped',
          lastErrorCode: 0,
          lastErrorMessage: ''
        };
      },
      safeResetLocalSessionState: async () => ({
        generation: 11,
        requestId: 'req_10',
        phase: ProbeModels.Stage1ProbePhase.IDLE,
        osVpnCheck: ProbeModels.SystemVpnActiveCheck.NO_VPN,
        extensionAlive: false,
        tunFd: -1,
        note: 'safe_reset',
        lastErrorCode: 0,
        lastErrorMessage: ''
      }),
      recordStopVerifyTimeout: () => {},
      getBridge: () => ({
        loadUiControlState: () => uiCtrl,
        loadExtensionSnapshot: () => extSnap,
        clearRuntimeSingBoxConfig: () => {}
      })
    };
    if (opts.stubLaunch) {
      ctrl.startStage2SessionInternal = async () => {
        launchCount += 1;
        return sm.getSnapshot();
      };
    }
    return { ctrl, sm, rp, getLaunchCount: () => launchCount, getExtSnap: () => extSnap };
  }

  it('clears lastProfile/lastTunConfig/lastExtraOutbounds on manual stop, revocation, force-stop cold start, and profile delete, while keeping them for controlled rebuild', async () => {
    // 1. Manual stop clears retained context; notification reconnect CANNOT resurrect old session
    const hManual = createControllerHarness({ stubLaunch: true });
    await hManual.ctrl.stopSession();
    assert.equal(hManual.ctrl.lastProfile, null, 'manual stop must clear lastProfile');
    assert.equal(hManual.ctrl.lastTunConfig, null, 'manual stop must clear lastTunConfig');
    assert.deepEqual(hManual.ctrl.lastExtraOutbounds, [], 'manual stop must clear lastExtraOutbounds');
    assert.equal(hManual.ctrl.hasActiveReconnectContext(), false);
    const reconSnap = await hManual.ctrl.handleNotificationAction('reconnect');
    assert.equal(reconSnap.state, ProbeModels.ConnectionState.ACTION_REQUIRED);
    assert.equal(reconSnap.errorCode, 'ERR_RECONNECT_CONTEXT_MISSING');
    assert.equal(hManual.getLaunchCount(), 0, 'empty/cleared context must NEVER resurrect old connection');

    // 2. Force-stop cold start (verifyingReattach && NO_VPN) clears retained context
    const hCold = createControllerHarness({ stubLaunch: true });
    hCold.ctrl.reattachVerificationPending = true;
    hCold.ctrl.reconcileIntoStateMachine(
      {
        generation: 10,
        requestId: 'req_10',
        phase: ProbeModels.Stage1ProbePhase.IDLE,
        osVpnCheck: ProbeModels.SystemVpnActiveCheck.NO_VPN,
        extensionAlive: false,
        tunFd: -1,
        note: 'force_stopped_no_vpn',
        lastErrorCode: 0,
        lastErrorMessage: ''
      },
      { ...hCold.getExtSnap(), extensionAlive: false, lifecycleState: ProbeModels.ExtensionLifecycleState.DESTROYED }
    );
    assert.equal(hCold.ctrl.lastProfile, null, 'force-stop cold start NO_VPN must clear lastProfile');
    assert.equal(hCold.ctrl.lastTunConfig, null);
    assert.deepEqual(hCold.ctrl.lastExtraOutbounds, []);

    // 3. System revocation (externalNoVpnTermination) clears retained context
    const hRev = createControllerHarness({ stubLaunch: true });
    hRev.ctrl.reconcileIntoStateMachine(
      {
        generation: 10,
        requestId: 'req_10',
        phase: ProbeModels.Stage1ProbePhase.IDLE,
        osVpnCheck: ProbeModels.SystemVpnActiveCheck.NO_VPN,
        extensionAlive: false,
        tunFd: -1,
        note: 'revoked',
        lastErrorCode: 0,
        lastErrorMessage: ''
      },
      { ...hRev.getExtSnap(), extensionAlive: false, lifecycleState: ProbeModels.ExtensionLifecycleState.ERROR }
    );
    assert.equal(hRev.ctrl.lastProfile, null, 'revocation must clear lastProfile');
    assert.equal(hRev.ctrl.lastTunConfig, null);
    assert.deepEqual(hRev.ctrl.lastExtraOutbounds, []);

    // 4. Controlled rebuild (clearDesire = false) PRESERVES lastProfile / lastTunConfig / lastExtraOutbounds!
    const hRebuild = createControllerHarness({ stubLaunch: true });
    await hRebuild.ctrl.requestConfirmedRebuild('auto_recovery', 'controlled_rebuild_test');
    assert.equal(hRebuild.getLaunchCount(), 1, 'controlled rebuild must launch with retained context');
    assert.equal(hRebuild.ctrl.lastProfile?.profileId, 'p_main', 'controlled rebuild must keep lastProfile');
    assert.ok(hRebuild.ctrl.lastTunConfig !== null, 'controlled rebuild must keep lastTunConfig');
    assert.equal(hRebuild.ctrl.lastExtraOutbounds.length, 1, 'controlled rebuild must keep lastExtraOutbounds');

    // 5. Desktop widget with empty selection NEVER offers connect/reconnect to resurrect old connection
    const card = WidgetMod.WidgetAndLiveViewAdapter.buildDesktopWidgetData({
      state: ProbeModels.ConnectionState.DISCONNECTED,
      isVerifying: false,
      hasVerifiedReceipt: false,
      scopeCompactTag: '华为浏览器',
      connectedDurationMs: 0,
      locale: 'zh-Hans',
      liveViewApiAvailable: false,
      liveViewPermissionGranted: false,
      hasSelectedProfile: false
    });
    assert.equal(card.primaryAction, 'open_app', 'empty selection widget must open app to choose node, never connect');
  });

  it('option-based backup restore syncs UI/runtime state and preserves pending-effect notice across CONNECTING, RETRYING, and CONNECTED', () => {
    const backupSvc = new BackupMod.EncryptedBackupService(createNodeCryptoProvider());
    const passphrase = 'Night19-Option-Restore-Passphrase-2026!';
    const baseSettings = {
      schemaVersion: 2,
      allowBackgroundRun: true,
      lowPowerModeEnabled: false,
      autoReconnectOnNetworkSwitch: true,
      allowFreeOsMemoryOnDrop: true,
      themePreference: 'dark',
      themeMode: 'dark',
      languagePreference: 'zh-Hans',
      mtu: 1400,
      updatedAtMs: 1700000000000
    };
    const baseSplit = {
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      selectedBundles: ['com.huawei.hmos.browser'],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: [],
      containerDerivedServiceIds: [],
      userDirectDomains: [],
      userProxyDomains: [],
      userDirectExactDomains: [],
      userProxyExactDomains: [],
      appExceptions: [],
      serviceNodeOverrides: [],
      confirmedScopeFingerprint: '',
      confirmedScopeSnapshot: null,
      confirmedManualEnabledServiceIds: [],
      confirmedContainerDerivedServiceIds: [],
      confirmedAppExceptionsSnapshot: [],
      confirmedServiceNodeOverridesSnapshot: [],
      preSafePlanScopeSnapshot: null,
      confirmedPreSafePlanScopeSnapshot: null,
      preferredContainerHosts: [],
      preferredContainerServiceIds: [],
      manualPresetSelections: []
    };
    // Export backup with same MTU=1400 and conservative scope (no scope confirmation!), ONLY differing in
    // userDirectDomains + autoReconnect=false + lowPower=true so the bug during CONNECTING/RETRYING reproduces!
    const incomingSettings = {
      ...baseSettings,
      lowPowerModeEnabled: true,
      autoReconnectOnNetworkSwitch: false,
      languagePreference: 'en'
    };
    const incomingSplit = {
      ...baseSplit,
      userDirectDomains: ['custom-direct.cn']
    };
    const exp = backupSvc.exportEncryptedBackup(passphrase, incomingSettings, incomingSplit, [], 1700000001000);
    assert.equal(exp.ok, true);

    for (const activeState of [
      ProbeModels.ConnectionState.CONNECTING,
      ProbeModels.ConnectionState.RETRYING,
      ProbeModels.ConnectionState.CONNECTED
    ]) {
      let curSettings = { ...baseSettings };
      let curSplit = structuredClone(baseSplit);
      const preview = backupSvc.previewEncryptedRestore(exp.envelopeJson, passphrase, curSettings, curSplit, []);
      assert.equal(preview.ok, true);

      let ctrlLiveState = activeState;
      const appliedAutoRec = [];
      const appliedLowPower = [];
      const inst = new IndexRestoreClass();
      Object.assign(inst, {
        backupBusy: false,
        systemIsDarkMode: true,
        systemLanguageTag: 'zh-Hans',
        connState: activeState,
        settingsSnap: curSettings,
        backupRestorePreview: preview,
        backupStatusText: '',
        backupStatusIsError: false,
        settingsFeedbackText: '',
        settingsFeedbackIsError: false,
        pendingRestoreReconnectNotice: '',
        // ActiveScopeReceiptTracker reports hasPendingChanges=false during CONNECTING/RETRYING!
        scopeSyncStatus: { hasPendingChanges: activeState === ProbeModels.ConnectionState.CONNECTED },
        splitResolution: { requiresScopeConfirmation: false },
        settingsStore: {
          getSnapshot: () => ({ ...curSettings }),
          restoreSnapshot: (next) => { curSettings = { ...next }; return true; }
        },
        splitStore: {
          captureEditableSnapshot: () => structuredClone(curSplit),
          restoreEditableSnapshot: (next) => { curSplit = structuredClone(next); return true; }
        },
        controller: {
          getStateSnapshot: () => ({ state: ctrlLiveState, generation: 1, errorCode: '', errorMessage: '' }),
          setAllowBackgroundRun: () => {},
          setLowPowerMode: (v) => appliedLowPower.push(v),
          setAutoReconnectEnabled: (v) => {
            appliedAutoRec.push(v);
            if (!v && ctrlLiveState === ProbeModels.ConnectionState.RETRYING) {
              ctrlLiveState = ProbeModels.ConnectionState.FAILED;
            }
          },
          setAllowFreeOsMemoryOnDrop: () => {},
          setDisplayLocale: () => {},
          bumpConfigRevision: () => {}
        },
        collectExistingProfileIds: () => [],
        getResolvedLocale: () => LocaleMod.LocaleManager.resolveLocale(inst.settingsSnap.languagePreference, inst.systemLanguageTag),
        refreshSplitView: () => {},
        syncRuntimeAndRefreshUi: () => { inst.connState = ctrlLiveState; },
        ensureForegroundDisplayTimerState: () => {},
        updateQuickSurfaceStatusText: () => {}
      });

      inst.handleConfirmEncryptedRestore([]);
      assert.equal(inst.backupStatusIsError, false, `${activeState}: restore must succeed`);
      assert.deepEqual(appliedLowPower, [true], `${activeState}: immediate runtime pref lowPower must sync`);
      assert.deepEqual(appliedAutoRec, [false], `${activeState}: immediate runtime pref autoReconnect must sync`);
      assert.equal(inst.connState, ctrlLiveState, `${activeState}: UI connState must stay synced with live controller state`);
      assert.ok(
        inst.backupStatusText.includes('重新连接后生效'),
        `${activeState}: pending-effect notice must be retained even when scopeSyncStatus.hasPendingChanges was false (got: ${inst.backupStatusText})`
      );
      assert.ok(
        inst.pendingRestoreReconnectNotice.length > 0,
        `${activeState}: pendingRestoreReconnectNotice must be preserved on Index`
      );
    }
  });

  it('Index failover idle path honours mid-flight cancel, reports truthful pause on rollback persist failure, and resyncs Toggle via applyNodeFailoverSave', async () => {
    const storage = new MemoryStorage();
    const store = new FailoverMod.NodeFailoverSettingsStore(storage);
    store.load();

    const inst = new IndexFailoverClass();
    inst.nodeQualityStore = null;
    inst.savedClashStore = null;
    inst.refreshClashGroupRows = () => {};
    inst.nodeFailoverStore = store;
    inst.nodeFailoverPolicy = new FailoverMod.NodeFailoverPolicy((id) => id === 'node_a' || id === 'node_b');
    inst.allSavedNodes = [
      { profileId: 'node_a', name: 'Node A' },
      { profileId: 'node_b', name: 'Node B' }
    ];
    inst.profileStore = {
      getSelectedProfileId: () => 'node_a',
      getProfileMeta: (id) => (id === 'node_a' ? { profileId: 'node_a', name: 'Node A' } : (id === 'node_b' ? { profileId: 'node_b', name: 'Node B' } : null))
    };
    inst.failoverSettings = store.getSettings();
    inst.failoverSwitchSyncRev = 0;
    inst.failoverPinSyncRev = 0;
    inst.failoverFeedbackText = '';
    inst.failoverFeedbackIsError = false;
    inst.settingsFeedbackText = '';
    inst.settingsFeedbackIsError = false;
    inst.activeSwitchExec = null;
    inst.switchExecSeq = 0;
    inst.clashGroupsDoc = { schemaVersion: 1, activeSourceId: '', activeGroupId: '', sources: [] };
    inst.smartNodeCoordinator = { isRunning: () => false, cancel: () => {} };
    inst.getLocalizedBundle = () => LocaleMod.LocaleManager.getBundle('zh-Hans');
    inst.profileNameOf = (id) => (id === 'node_a' ? 'Node A' : (id === 'node_b' ? 'Node B' : ''));

    // 1. Disconnected with empty list: failoverCanEnable=false, addable excludes current primary node_a
    inst.refreshNodeFailoverLists();
    assert.equal(inst.failoverCanEnable, false);
    assert.deepEqual(inst.failoverAddableNodes.map((n) => n.profileId), ['node_b'], 'must never offer current primary A as backup');

    // 2. Trying to enable when empty bumps failoverSwitchSyncRev and marks error (NOT green success)
    const badEnable = store.setEnabled(true, 'node_a', ['node_a', 'node_b']);
    inst.applyNodeFailoverSave(badEnable, 'switch');
    assert.equal(inst.failoverSwitchSyncRev, 1);
    assert.equal(inst.failoverFeedbackIsError, true);
    assert.equal(inst.settingsFeedbackIsError, true);
    assert.equal(inst.failoverSettings.enabled, false);

    // 3. Adding self rejected cleanly
    const selfAdd = store.addCandidate('node_a', 'node_a');
    inst.applyNodeFailoverSave(selfAdd, 'list');
    assert.equal(selfAdd.ok, false);
    assert.equal(inst.failoverFeedbackIsError, true);
    assert.ok(inst.failoverFeedbackText.includes('当前主节点'));

    // 4. Add B, enable, then run startFailoverTargetFromIdle where B fails AND selectProfile(A) fails to persist
    assert.equal(store.addCandidate('node_b', 'node_a').ok, true);
    inst.applyNodeFailoverSave(store.setEnabled(true, 'node_a', ['node_a', 'node_b']), 'switch');
    assert.equal(inst.failoverSettings.enabled, true);
    assert.equal(inst.failoverCanEnable, true);

    let selectedId = 'node_a';
    const homeMsgs = [];
    const activeSplitRes = {
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      allowedApplications: ['com.huawei.hmos.browser'],
      blockedApplications: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: [],
      userDirectDomains: [],
      userProxyDomains: [],
      userDirectExactDomains: [],
      userProxyExactDomains: [],
      serviceNodeBindings: [],
      valid: true,
      requiresScopeConfirmation: false,
      scopeExpansionConfirmed: true,
      candidateScopeFingerprint: 'fp_idle_rb',
      summaryText: '华为浏览器'
    };
    inst.connState = ProbeModels.ConnectionState.FAILED;
    inst.isBusy = false;
    inst.isStoppingBusy = false;
    inst.isSwitchingProfile = false;
    inst.clashGroupsDoc = { schemaVersion: 1, activeSourceId: '', activeGroupId: '', sources: [] };
    inst.failoverSettings = { enabled: true, pinned: false, candidateProfileIds: ['node_b'] };
    inst.smartNodeCoordinator = { isRunning: () => false, cancel: () => {} };
    inst.settingsSnap = { mtu: 1400, lowPowerModeEnabled: true, autoReconnectOnNetworkSwitch: true, allowBackgroundRun: true };
    inst.serviceGroupsDoc = { packVersion: '2026.12.18', groups: [] };
    inst.rulePackManager = { getStatus: () => ({ activeVersion: '2026.12.18', source: 'bundled', verifiedSha256: true }) };
    inst.lastFailoverBlueprint = {
      receiptVerified: true,
      appliedScopeFingerprint: 'fp_idle_rb',
      splitResolution: activeSplitRes,
      appliedSplitSnapshot: { tag: 'snap_a' },
      dnsPolicy: { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '8.8.8.8', remoteDnsType: 'tls', bypassPrivateCidrs: true },
      mtu: 1400,
      rulePackVersion: '2026.12.18',
      serviceGroupsVersion: '2026.12.18',
      dedicatedProfileIds: []
    };
    inst.probeService = { getSelfBundleName: () => 'com.linkflow.harmonyos.probe' };
    inst.splitStore = { captureEditableSnapshot: () => ({ tag: 'snap_a' }) };
    inst.profileStore = {
      getSelectedProfileId: () => selectedId,
      getProfileMeta: (id) => ({ profileId: id, name: id === 'node_a' ? 'Node A' : 'Node B' }),
      resolveProfileForConnect: (id) => ({ ok: true, profile: { profileId: id, label: id }, errorCode: '', errorMessage: '' }),
      selectProfile: (id) => {
        if (id === 'node_a') {
          return false; // Persist failure restoring A!
        }
        selectedId = id;
        return true;
      }
    };
    inst.resolveExtraOutboundsForSplit = () => ({ ok: true, entries: [], missingProfileIds: [], errorCode: '', errorMessage: '' });
    inst.controller = {
      getStateSnapshot: () => ({ state: ProbeModels.ConnectionState.FAILED, generation: 30, errorCode: 'ERR_RECOVERY_TERMINAL_L4', errorMessage: '' }),
      getActiveScopeReceipt: () => ({ active: false }),
      stopSession: async () => ({ state: ProbeModels.ConnectionState.DISCONNECTED, generation: 30 }),
      stopSessionIfGenerationMatches: async () => ({ state: ProbeModels.ConnectionState.DISCONNECTED, generation: 31 }),
      awaitSessionSettlement: async () => ({ state: ProbeModels.ConnectionState.FAILED, generation: 31, errorCode: 'ERR_B_DOWN', errorMessage: 'down' }),
      startFormalClientSession: async () => ({ state: ProbeModels.ConnectionState.FAILED, generation: 31, errorCode: 'ERR_B_DOWN', errorMessage: 'down' })
    };
    inst.setHomeFeedback = (msg, isErr) => homeMsgs.push({ msg, isErr });
    inst.refreshProfilesView = () => {};
    inst.syncRuntimeAndRefreshUi = () => {};
    inst.buildCurrentRulePackContext = () => ({ packVersion: '2026.12.18', source: 'bundled', verifiedSha256: true });
    inst.nodeFailoverPolicy.onUserStarted(1000);

    await inst.runAutomaticFailover('node_b', 'SWITCH_RECOVERY_EXHAUSTED');

    assert.equal(selectedId, 'node_b', 'actual persisted selection stays node_b');
    assert.equal(inst.nodeFailoverPolicy.getStatus(2000).autoStopped, true, 'must pause automatic failover on rollback persist failure');
    const lastMsg = homeMsgs[homeMsgs.length - 1];
    assert.equal(lastMsg.isErr, true);
    assert.ok(!lastMsg.msg.includes('已恢复原来的节点选择'), 'must NEVER lie that A was restored');
    assert.ok(lastMsg.msg.includes('Node B'), 'must report actual remaining selection truthfully');

    // 5. Desktop card persisted profile selection check
    const emptyStorage = new MemoryStorage();
    assert.equal(WidgetMod.WidgetAndLiveViewAdapter.hasPersistedSelectedProfile(emptyStorage), false);
    emptyStorage.writeTextAtomic('linkflow_profiles_v1.json', JSON.stringify({
      selectedProfileId: 'node_a',
      profiles: [{ profileId: 'node_a' }]
    }));
    assert.equal(WidgetMod.WidgetAndLiveViewAdapter.hasPersistedSelectedProfile(emptyStorage), true);
    emptyStorage.writeTextAtomic('linkflow_profiles_v1.json', JSON.stringify({
      selectedProfileId: '',
      profiles: [{ profileId: 'node_a' }]
    }));
    assert.equal(WidgetMod.WidgetAndLiveViewAdapter.hasPersistedSelectedProfile(emptyStorage), false);
  });
});
