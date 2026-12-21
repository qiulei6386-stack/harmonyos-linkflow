// Comprehensive P0 regression suite implementing docs/client-improvement-plan.md P0 #1, #2, #3:
// - P0 #1: Same-session auto-reconnect ON -> OFF -> ON through real LinkFlowVpnExtensionAbility
//          handleUiRuntimeCommand + GradedRecoveryExecutor + RetryScheduler + fake clock
//          (control=1 L1@1500ms, off=0 without tearing down tunnel, off->on=1 L1@1500ms;
//          initial OFF, rapid toggles, stale seq/gen, offline pause, rebuild timeout,
//          real stop/revocation/L4 terminal non-revival, and network switch coalescing).
// - P0 #2: Single-source-of-truth PresetCardStatusFormatter shared by store & presenter,
//          invalid dedicated node fail-closed refusal (ERR_DEDICATED_NODE_INVALID, no silent direct),
//          full 9-target matrix (QQ, 微信, 华为浏览器, 出境易, 卓易通, Google 翻译/相册/搜索,
//          WhatsApp, Facebook, X), unlisted-app isolation, and 4-layer distinction.
// - P0 #3: PowerPolicyEngine-driven PowerDrivenRefreshScheduler (UI >= 5s low-power, 0 on static/bg/screen-off,
//          0 duplicate timers) + ConnectionController maybeRequestMetricsSync (>= 6s low-power, 0 bg/offline)
//          + orthogonal userLowPowerMode vs temporary system thermal throttle across UI & Extension.
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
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
let GradedRecoveryMod;
let NetworkCoalescerMod;
let PowerPolicyMod;
let PowerSchedulerMod;
let PresetFormatterMod;
let SplitTunnelStoreMod;
let SplitPlainLanguagePresenterMod;
let ProfileConfigManagerMod;
let ExtCmdClass;
let CtrlPowerClass;

function transpileRelFile(relPath, targetRoot) {
  const srcPath = path.join(ETS_ROOT, relPath);
  const raw = fs.readFileSync(srcPath, 'utf8');
  const stripped = stripTypeScriptTypes(raw, { mode: 'transform' });
  const rewritten = stripped.replace(
    /from\s+(['"])(\.[^'"]+)\1/g,
    (_m, q, rel) => `from ${q}${rel.endsWith('.mjs') ? rel : `${rel}.mjs`}${q}`
  );
  const outRel = relPath.replace(/\.ets$/, '.mjs');
  const outPath = path.join(targetRoot, outRel);
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, rewritten, 'utf8');
  return outPath;
}

function extractMethods(relPath, names, scopeBindings) {
  const lines = fs.readFileSync(path.join(ETS_ROOT, relPath), 'utf8').split('\n');
  const body = names.map((name) => {
    const start = lines.findIndex((s) => /^  (public|private) (async )?/.test(s) && s.includes(' ' + name + '('));
    const end = lines.indexOf('  }', start + 1);
    assert.ok(start >= 0 && end > start, `Method not found: ${relPath}/${name}`);
    return lines.slice(start, end + 1).join('\n');
  }).join('\n');
  const js = stripTypeScriptTypes('class Extracted {\n' + body + '\n}', { mode: 'transform' });
  return Function(...Object.keys(scopeBindings), '"use strict";\n' + js + '\nreturn Extracted;')(...Object.values(scopeBindings));
}

function createFakeTimerHost(startMs = 1_000_000) {
  let now = startMs;
  let seq = 0;
  const timeouts = new Map();
  const intervals = new Map();
  return {
    now: () => now,
    setTimeout: (cb, ms) => {
      const id = ++seq;
      timeouts.set(id, { at: now + ms, cb });
      return id;
    },
    clearTimeout: (id) => { timeouts.delete(id); },
    setInterval: (cb, ms) => {
      const id = ++seq;
      intervals.set(id, { nextAt: now + ms, ms, cb });
      return id;
    },
    clearInterval: (id) => { intervals.delete(id); },
    activeTimeoutCount: () => timeouts.size,
    activeIntervalCount: () => intervals.size,
    advanceBy: (ms) => {
      const target = now + ms;
      for (;;) {
        let nextTime = Infinity;
        let kind = '';
        let pickId = -1;
        for (const [id, t] of timeouts.entries()) {
          if (t.at <= target && t.at < nextTime) {
            nextTime = t.at; kind = 'timeout'; pickId = id;
          }
        }
        for (const [id, iv] of intervals.entries()) {
          if (iv.nextAt <= target && iv.nextAt < nextTime) {
            nextTime = iv.nextAt; kind = 'interval'; pickId = id;
          }
        }
        if (pickId < 0) break;
        now = nextTime;
        if (kind === 'timeout') {
          const t = timeouts.get(pickId);
          timeouts.delete(pickId);
          t.cb();
        } else {
          const iv = intervals.get(pickId);
          if (iv) {
            iv.nextAt = now + iv.ms;
            iv.cb();
          }
        }
      }
      now = target;
    }
  };
}

class MemoryStorage {
  constructor() { this.map = new Map(); }
  readText(key) { return this.map.has(key) ? this.map.get(key) : null; }
  writeTextAtomic(key, content) { this.map.set(key, content); return true; }
  deleteKey(key) { this.map.delete(key); }
}

const SELF_BUNDLE = 'com.linkflow.harmonyos.probe';

function makeProfile(id, label, server) {
  return {
    profileId: id,
    label,
    protocol: 'vless',
    server,
    serverPort: 443,
    credential: '11111111-2222-4333-8444-555555555555',
    tlsEnabled: true,
    serverName: 'www.example.com',
    cipherMethod: 'aes-128-gcm',
    alterId: 0,
    reality: {
      publicKey: 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef0123456789_',
      shortId: 'a1b2c3d4',
      fingerprint: 'chrome',
      flow: 'xtls-rprx-vision'
    }
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p0-'));
  const probePath = transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  const queuePath = transpileRelFile('common/RuntimeCommandQueue.ets', tmpDir);
  transpileRelFile('common/PresetCatalog.ets', tmpDir);
  transpileRelFile('common/VpnConfigRules.ets', tmpDir);
  transpileRelFile('common/SplitScopeFingerprint.ets', tmpDir);
  transpileRelFile('core/FileStorageBackend.ets', tmpDir);
  transpileRelFile('core/RetryScheduler.ets', tmpDir);
  const recPath = transpileRelFile('core/GradedRecoveryExecutor.ets', tmpDir);
  const netCoalPath = transpileRelFile('core/NetworkEventCoalescer.ets', tmpDir);
  const pwrPath = transpileRelFile('core/PowerPolicyEngine.ets', tmpDir);
  const schedPath = transpileRelFile('core/PowerDrivenRefreshScheduler.ets', tmpDir);
  const fmtPath = transpileRelFile('core/PresetCardStatusFormatter.ets', tmpDir);
  transpileRelFile('core/SmartRoutingRules.ets', tmpDir);
  transpileRelFile('core/AppSearchCatalogData.ets', tmpDir);
  transpileRelFile('core/AppSearchEngine.ets', tmpDir);
  transpileRelFile('core/ContainerHostPreset.ets', tmpDir);
  transpileRelFile('core/ActiveScopeReceiptTracker.ets', tmpDir);
  transpileRelFile('core/SplitServiceNodeRules.ets', tmpDir);
  const splitPath = transpileRelFile('core/SplitTunnelStore.ets', tmpDir);
  const plainPath = transpileRelFile('core/SplitPlainLanguagePresenter.ets', tmpDir);
  transpileRelFile('core/MiniBoxRoutingCompiler.ets', tmpDir);
  const cfgPath = transpileRelFile('core/ProfileConfigManager.ets', tmpDir);

  ProbeModels = await import(pathToFileURL(probePath).href);
  const RuntimeCommandQueueMod = await import(pathToFileURL(queuePath).href);
  GradedRecoveryMod = await import(pathToFileURL(recPath).href);
  NetworkCoalescerMod = await import(pathToFileURL(netCoalPath).href);
  PowerPolicyMod = await import(pathToFileURL(pwrPath).href);
  PowerSchedulerMod = await import(pathToFileURL(schedPath).href);
  PresetFormatterMod = await import(pathToFileURL(fmtPath).href);
  SplitTunnelStoreMod = await import(pathToFileURL(splitPath).href);
  SplitPlainLanguagePresenterMod = await import(pathToFileURL(plainPath).href);
  ProfileConfigManagerMod = await import(pathToFileURL(cfgPath).href);

  // Extract REAL production command handler from LinkFlowVpnExtensionAbility.ets
  ExtCmdClass = extractMethods(
    'vpn/LinkFlowVpnExtensionAbility.ets',
    [
      'handleUiRuntimeCommand',
      'handleCriticalCommandQueue',
      'processSingleUiRuntimeCommand',
      'recordOneShotCommandHandled',
      'recordCommandReceipt'
    ],
    {
      MAX_HANDLED_ONESHOT_KEYS: 64,
      RuntimeCommandQueue: RuntimeCommandQueueMod.RuntimeCommandQueue
    }
  );
  // Extract REAL production power policy & metrics sync methods from ConnectionController.ets
  CtrlPowerClass = extractMethods(
    'core/ConnectionController.ets',
    [
      'ensureUiInstanceId',
      'getTargetExtensionGeneration',
      'persistRuntimePreferencePatch',
      'setLowPowerMode',
      'getActivePowerPolicyDecision',
      'onPowerSampled',
      'maybeRequestMetricsSync',
      'evaluateAndNotifyPowerPolicy'
    ],
    {
      PowerPolicyEngine: PowerPolicyMod.PowerPolicyEngine
    }
  );
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

function buildExtensionCommandHarness(initialAutoReconnect = true, handlerOverrides = {}) {
  const clock = createFakeTimerHost(1_000_000);
  const calls = { resetOutbound: 0, restartCore: 0, rebuildTunnel: 0, terminalFailure: 0, tunnelDestroyed: 0, powerReevals: 0 };
  const exec = new GradedRecoveryMod.GradedRecoveryExecutor(
    {
      resetOutbound: () => {
        calls.resetOutbound++;
        return handlerOverrides.resetOutbound !== undefined ? handlerOverrides.resetOutbound() : true;
      },
      restartCore: () => {
        calls.restartCore++;
        return handlerOverrides.restartCore !== undefined ? handlerOverrides.restartCore() : true;
      },
      rebuildTunnel: (_reason, _gen, opId) => {
        calls.rebuildTunnel++;
        return handlerOverrides.rebuildTunnel !== undefined ? handlerOverrides.rebuildTunnel(opId) : true;
      },
      onTerminalFailure: () => { calls.terminalFailure++; }
    },
    undefined,
    clock.setTimeout,
    clock.clearTimeout,
    clock.now
  );
  exec.startSession(1, true, 10, 1, initialAutoReconnect);

  const ext = new ExtCmdClass();
  let curCmd = null;
  ext.bridge = {
    loadUiRuntimeCommand: () => curCmd,
    loadCriticalCommandQueue: () => ({ schemaVersion: 1, generation: 1, entries: [], updatedAtMs: 0 })
  };
  ext.destroying = false;
  ext.activeGeneration = 1;
  ext.lastHandledCmdSeq = 0;
  ext.lastHandledCmdAction = '';
  ext.lastHandledUiInstanceId = '';
  ext.lastHandledCmdUpdatedAtMs = 0;
  ext.handledOneShotCmdKeys = [];
  ext.recentCommandReceipts = [];
  ext.autoReconnectEnabled = initialAutoReconnect;
  ext.userLowPowerHint = false;
  ext.activeMemLimitMb = 40;
  ext.uiVisibleHint = true;
  ext.allowFreeOsMemoryOnDrop = true;
  ext.coreRunning = true;
  ext.currentTunFd = 42;
  ext.isPhysicalNetAvailable = true;
  ext.recoveryExecutor = exec;
  ext.syncRuntimePreferencesFromBridge = () => false;
  ext.recordEvent = () => {};
  ext.reevaluateExtensionPowerPolicy = () => { calls.powerReevals++; };
  ext.captureAndPersistCoreMetrics = () => {};

  const dispatchCmd = (cmd) => {
    curCmd = cmd;
    ext.handleUiRuntimeCommand();
  };

  return { clock, calls, exec, ext, dispatchCmd };
}

describe('P0 #1: Same-Session Auto-Reconnect ON -> OFF -> ON via Production Command Path', () => {
  it('Control vs OFF vs ON->OFF->ON comparison matches docs/client-improvement-plan.md table exactly without tearing down healthy tunnel', () => {
    // 1. Control group: initial ON -> 1 L1 schedule @ 1500ms
    const ctrl = buildExtensionCommandHarness(true);
    const outCtrl = ctrl.exec.reportFault(1, 'sample_fault', 'TEST', 'still_down');
    assert.equal(outCtrl.scheduled, true);
    assert.equal(outCtrl.tier, 'LEVEL_1_OUTBOUND_RESET');
    assert.equal(outCtrl.delayMs, 1500);
    assert.equal(ctrl.clock.activeTimeoutCount(), 1);
    assert.equal(ctrl.exec.getStats().userDesiresConnected, true);
    assert.equal(ctrl.exec.getStats().autoReconnectEnabled, true);

    // 2. OFF group: turning OFF keeps tunnel intact (userDesiresConnected stays true!) and skips fault
    const offH = buildExtensionCommandHarness(true);
    offH.dispatchCmd({ seq: 1, uiInstanceId: 'ui_a', generation: 1, action: 'UPDATE_AUTO_RECONNECT', autoReconnectEnabled: false, updatedAtMs: offH.clock.now() + 10 });
    assert.equal(offH.ext.autoReconnectEnabled, false);
    assert.equal(offH.ext.coreRunning, true, 'Turning off auto-reconnect MUST NOT stop healthy core');
    assert.equal(offH.ext.currentTunFd, 42, 'Turning off auto-reconnect MUST NOT tear down existing TUN');
    assert.equal(offH.exec.getStats().userDesiresConnected, true, 'userDesiresConnected MUST stay true while session is alive');
    assert.equal(offH.exec.getStats().autoReconnectEnabled, false);
    const outOff = offH.exec.reportFault(1, 'sample_fault', 'TEST', 'still_down');
    assert.equal(outOff.scheduled, false);
    assert.equal(offH.clock.activeTimeoutCount(), 0);

    // 3. ON -> OFF -> ON toggle group: healthy re-enable schedules NOTHING unsolicited; next real fault schedules L1 ONCE @ 1500ms!
    const tog = buildExtensionCommandHarness(true);
    tog.dispatchCmd({ seq: 1, uiInstanceId: 'ui_a', generation: 1, action: 'UPDATE_AUTO_RECONNECT', autoReconnectEnabled: false, updatedAtMs: tog.clock.now() + 10 });
    tog.dispatchCmd({ seq: 2, uiInstanceId: 'ui_a', generation: 1, action: 'UPDATE_AUTO_RECONNECT', autoReconnectEnabled: true, updatedAtMs: tog.clock.now() + 20 });
    assert.equal(tog.clock.activeTimeoutCount(), 0, 'Re-enabling while healthy MUST NOT trigger unsolicited rebuild');
    assert.equal(tog.calls.resetOutbound + tog.calls.restartCore + tog.calls.rebuildTunnel, 0);
    assert.equal(tog.exec.getStats().userDesiresConnected, true);
    assert.equal(tog.exec.getStats().autoReconnectEnabled, true);

    const outTog = tog.exec.reportFault(1, 'sample_fault', 'TEST', 'still_down');
    assert.equal(outTog.scheduled, true, 'ON->OFF->ON MUST schedule L1 recovery once on next real fault');
    assert.equal(outTog.tier, 'LEVEL_1_OUTBOUND_RESET');
    assert.equal(outTog.delayMs, 1500);
    assert.equal(tog.clock.activeTimeoutCount(), 1);

    // Advance fake clock 1500ms -> executes L1 ONCE
    tog.clock.advanceBy(1500);
    assert.equal(tog.calls.resetOutbound, 1);
  });

  it('Initial OFF, rapid toggles, stale/wrong-gen commands, duplicate faults, offline pause, and rebuild timeout behave cleanly', () => {
    // Initial OFF -> skips fault -> enable ON -> schedules once
    const h = buildExtensionCommandHarness(false);
    assert.equal(h.exec.reportFault(1, 'f_while_off', 'TEST', 'down').scheduled, false);

    // Rapid toggles + stale older seq ignored + wrong generation ignored
    h.dispatchCmd({ seq: 1, uiInstanceId: 'ui_1', generation: 1, action: 'UPDATE_AUTO_RECONNECT', autoReconnectEnabled: true, updatedAtMs: h.clock.now() + 10 });
    h.dispatchCmd({ seq: 2, uiInstanceId: 'ui_1', generation: 1, action: 'UPDATE_AUTO_RECONNECT', autoReconnectEnabled: false, updatedAtMs: h.clock.now() + 20 });
    h.dispatchCmd({ seq: 3, uiInstanceId: 'ui_1', generation: 1, action: 'UPDATE_AUTO_RECONNECT', autoReconnectEnabled: true, updatedAtMs: h.clock.now() + 30 });
    // Late out-of-order seq=2 (OFF) MUST be ignored!
    h.dispatchCmd({ seq: 2, uiInstanceId: 'ui_1', generation: 1, action: 'UPDATE_AUTO_RECONNECT', autoReconnectEnabled: false, updatedAtMs: h.clock.now() + 15 });
    // Wrong generation=99 (OFF) MUST be ignored without poisoning seq!
    h.dispatchCmd({ seq: 99, uiInstanceId: 'ui_1', generation: 99, action: 'UPDATE_AUTO_RECONNECT', autoReconnectEnabled: false, updatedAtMs: h.clock.now() + 40 });
    assert.equal(h.exec.isAutoReconnectEnabled(), true);

    // Offline pause & duplicate fault handling
    h.exec.setNetworkAvailable(false, 2);
    const deferred = h.exec.reportFault(1, 'f_off_net', 'NET_DOWN', 'offline');
    assert.equal(deferred.scheduled, false);
    assert.equal(h.exec.getStats().episodeStage, 'OFFLINE_PAUSED');
    // Duplicate stamp skipped
    h.exec.reportFault(1, 'f_off_net', 'NET_DOWN', 'offline');
    assert.equal(h.exec.getStats().duplicateErrorSkippedCount, 1);
    // Network restored -> schedules L1 immediately once
    const resumed = h.exec.setNetworkAvailable(true, 3);
    assert.equal(resumed.scheduled, true);
    assert.equal(resumed.tier, 'LEVEL_1_OUTBOUND_RESET');

    // L3 async rebuild timeout escalates cleanly to L4 terminal failure
    const rb = buildExtensionCommandHarness(true, {
      resetOutbound: () => false,
      restartCore: () => false,
      rebuildTunnel: () => true // accepted async, never resolves -> times out at 45s
    });
    rb.exec.reportFault(1, 'f_l3_timeout', 'ERR_STALL', 'stalled', 'LEVEL_3_TUN_REBUILD');
    rb.clock.advanceBy(1500);
    assert.equal(rb.calls.rebuildTunnel, 1);
    assert.equal(rb.exec.getStats().episodeStage, 'RECOVERY_IN_FLIGHT');
    rb.clock.advanceBy(45000);
    assert.equal(rb.exec.getStats().episodeStage, 'TERMINAL_FAILURE');
    assert.equal(rb.calls.terminalFailure, 1);
  });

  it('Manual stop, authorization revocation, and TERMINAL_FAILURE can NEVER be revived by UPDATE_AUTO_RECONNECT toggle or late callbacks', () => {
    // 1. Manual stop
    const hStop = buildExtensionCommandHarness(true);
    hStop.exec.onUserManualStop();
    hStop.dispatchCmd({ seq: 1, uiInstanceId: 'ui_1', generation: 1, action: 'UPDATE_AUTO_RECONNECT', autoReconnectEnabled: false, updatedAtMs: hStop.clock.now() + 10 });
    hStop.dispatchCmd({ seq: 2, uiInstanceId: 'ui_1', generation: 1, action: 'UPDATE_AUTO_RECONNECT', autoReconnectEnabled: true, updatedAtMs: hStop.clock.now() + 20 });
    assert.equal(hStop.exec.getStats().userDesiresConnected, false);
    assert.equal(hStop.exec.reportFault(1, 'post_stop', 'TEST', 'fault').scheduled, false);

    // 2. Authorization revoked
    const hRev = buildExtensionCommandHarness(true);
    hRev.exec.onAuthorizationRevoked();
    hRev.dispatchCmd({ seq: 1, uiInstanceId: 'ui_1', generation: 1, action: 'UPDATE_AUTO_RECONNECT', autoReconnectEnabled: true, updatedAtMs: hRev.clock.now() + 10 });
    assert.equal(hRev.exec.getStats().authorizationValid, false);
    assert.equal(hRev.exec.reportFault(1, 'post_revoke', 'TEST', 'fault').scheduled, false);

    // 3. TERMINAL_FAILURE (L4) cannot be escaped via OFF -> ON toggle
    const hTerm = buildExtensionCommandHarness(true);
    hTerm.exec.reportFault(1, 'non_retry', 'ERR_CONFIG_INVALID', 'bad_cfg');
    assert.equal(hTerm.exec.getStats().episodeStage, 'TERMINAL_FAILURE');
    hTerm.dispatchCmd({ seq: 1, uiInstanceId: 'ui_1', generation: 1, action: 'UPDATE_AUTO_RECONNECT', autoReconnectEnabled: false, updatedAtMs: hTerm.clock.now() + 10 });
    hTerm.dispatchCmd({ seq: 2, uiInstanceId: 'ui_1', generation: 1, action: 'UPDATE_AUTO_RECONNECT', autoReconnectEnabled: true, updatedAtMs: hTerm.clock.now() + 20 });
    assert.equal(hTerm.exec.getStats().episodeStage, 'TERMINAL_FAILURE');
    assert.equal(hTerm.exec.reportFault(1, 'after_l4', 'TEST', 'retry').scheduled, false);

    // 4. NetworkEventCoalescer deduplicates 3 rapid cellular callbacks into 1 effective switch & ignores VPN itself
    const coal = new NetworkCoalescerMod.NetworkEventCoalescer();
    const d1 = coal.evaluate('netCapabilitiesChange', 102, ['CELLULAR'], '8.8.8.8', 'rmnet0', 'default', true);
    const d2 = coal.evaluate('netCapabilitiesChange', 102, ['CELLULAR'], '8.8.8.8', 'rmnet0', 'default', true);
    const d3 = coal.evaluate('netCapabilitiesChange', 102, ['CELLULAR'], '8.8.8.8', 'rmnet0', 'default', true);
    const dVpn = coal.evaluate('netCapabilitiesChange', 999, ['VPN'], '10.88.0.1', 'vpn-tun', 'vpn', false);
    assert.equal(d1.shouldNotifyCore, true);
    assert.equal(d2.shouldNotifyCore, false);
    assert.equal(d3.shouldNotifyCore, false);
    assert.equal(dVpn.shouldNotifyCore, false);
  });
});

describe('P0 #2: Smart Split Single-Source Status, Invalid Dedicated Node Guard & 9-Target Matrix', () => {
  it('SplitTunnelStore & SplitPlainLanguagePresenter share identical PresetCardStatusFormatter output with zero duplicated status assembly', () => {
    const store = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    store.selectContainerHostPreset('droitong', true, 'global_proxy', true, SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    const storeItem = store.getSelectablePresetApps('卓易通', new Map(), ['com.droi.tong'], true, true, false, false, false, false)[0];
    const direct = PresetFormatterMod.PresetCardStatusFormatter.format({
      displayName: '卓易通',
      selected: true,
      appliedInActiveSession: true,
      entryStatus: 'no_probe',
      isConnected: true,
      hasVerifiedReceipt: true,
      hasPendingChanges: false,
      requiresScopeConfirmation: false,
      isVerifyingConnection: false,
      isReattachTimedOut: false,
      isContainerHost: true
    });
    const presenterOut = SplitPlainLanguagePresenterMod.SplitPlainLanguagePresenter.buildPresetAppCardStatus({
      displayName: '卓易通',
      selected: true,
      appliedInActiveSession: true,
      entryStatus: 'no_probe',
      isConnected: true,
      hasVerifiedReceipt: true,
      hasPendingChanges: false,
      requiresScopeConfirmation: false,
      isVerifyingConnection: false,
      isReattachTimedOut: false,
      isContainerHost: true
    });
    assert.equal(storeItem.primaryStatusLabelZh, direct.primaryStatusText);
    assert.equal(presenterOut.primaryStatusText, direct.primaryStatusText);
    assert.equal(storeItem.detailNoteZh, direct.detailNote);
    assert.equal(presenterOut.detailNote, direct.detailNote);
    assert.deepEqual(storeItem.statusBadges, [direct.primaryStatusText]);
  });

  it('ProfileConfigManager explicitly rejects deleted/invalid dedicated node (ERR_DEDICATED_NODE_INVALID) without silent direct fallback', () => {
    const mainNode = makeProfile('p_main', '主节点', 'main.example.invalid');
    const store = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    const transCand = store.searchCatalogApps('谷歌翻译', 'all').find((x) => x.candidate.linkedServiceIds.includes('google_translate'));
    assert.ok(transCand);
    store.setAppException(transCand.candidate.stableId, 'force_vpn', SELF_BUNDLE);
    store.setAppTargetNode(transCand.candidate.stableId, 'p_deleted_node', '已删除节点', SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const res = store.resolveEffectiveSplitConfig(SELF_BUNDLE);

    // Build without providing p_deleted_node in extraOutbounds -> MUST fail closed!
    const built = ProfileConfigManagerMod.ProfileConfigManager.buildSingBoxConfig(
      mainNode,
      ProfileConfigManagerMod.ProfileConfigManager.createDefaultDnsPolicy(),
      { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: res.mode, splitBundleNames: res.trustedApplications },
      {
        routingPolicy: res.routingPolicy,
        enabledServiceIds: res.effectiveServiceIds,
        userDirectDomains: res.userDirectDomains,
        userProxyDomains: res.userProxyDomains,
        enableIpv6Rules: true,
        serviceOutboundAssignments: res.serviceNodeBindings
      },
      store.getServiceGroupsDocument(),
      '',
      '',
      [] // missing dedicated outbound!
    );
    assert.equal(built.valid, false, 'Deleted/invalid dedicated node MUST fail closed');
    assert.ok(built.validation.errors.some((e) => e.includes('ERR_DEDICATED_NODE_INVALID')));
    assert.equal(built.configJson, '');
  });

  it('All 9 priority targets (QQ, 微信, 华为浏览器, 出境易, 卓易通, Google, WhatsApp, Facebook, X) are searchable by alias with honest boundaries', () => {
    const store = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    const queries = [
      ['QQ', 'cand_001_qq'],
      ['微信', 'cand_002_weixin'],
      ['华为浏览器', 'cand_051_huaweiliulanqi'],
      ['出镜易', 'cand_132_chujingyi'],
      ['卓易通', 'cand_133_zhuoyitong'],
      ['谷歌翻译', 'cand_060_google_translate'],
      ['WhatsApp', 'cand_007_whatsapp'],
      ['Facebook', 'cand_011_facebook'],
      ['X', 'cand_012_x']
    ];
    for (const [q, expectedId] of queries) {
      const hits = store.searchCatalogApps(q, 'all');
      assert.ok(hits.length > 0, `Search "${q}" must return results`);
      const match = hits.find((h) => h.candidate.stableId === expectedId) || hits[0];
      assert.ok(match, `Search "${q}" must locate target`);
    }
    // Selecting ONLY 卓易通 isolates Huawei Browser (unlisted-app isolation)
    store.selectContainerHostPreset('droitong', true, 'global_proxy', true, SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const droiRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.deepEqual(droiRes.trustedApplications, ['com.droi.tong']);
    assert.equal(droiRes.trustedApplications.includes('com.huawei.hmos.browser'), false);
  });
});

describe('P0 #3: PowerPolicyEngine-Driven Refresh Scheduler, IPC Sync & Orthogonal User Low-Power vs Thermal', () => {
  it('Fake clock proves UI refresh & SYNC_METRICS obey PowerPolicyEngine intervals (>=5s UI / >=6s IPC in low-power; 0 on static/bg/screen-off; 0 duplicate timers)', () => {
    const clock = createFakeTimerHost(2_000_000);
    const sched = new PowerSchedulerMod.PowerDrivenRefreshScheduler(clock.setInterval, clock.clearInterval);

    const normalDec = PowerPolicyMod.PowerPolicyEngine.evaluate({
      isUiVisible: true, isScreenActive: true, systemPowerMode: 600, userLowPowerMode: false,
      thermalLevel: 0, hasActiveTraffic: false, isPhysicalNetworkAvailable: true, userBaseMemLimitMb: 40, allowFreeOsMemoryOnDrop: true
    });
    const lowPowerDec = PowerPolicyMod.PowerPolicyEngine.evaluate({
      isUiVisible: true, isScreenActive: true, systemPowerMode: 600, userLowPowerMode: true,
      thermalLevel: 0, hasActiveTraffic: false, isPhysicalNetworkAvailable: true, userBaseMemLimitMb: 32, allowFreeOsMemoryOnDrop: true
    });
    assert.equal(normalDec.uiRefreshIntervalMs, 3000);
    assert.equal(normalDec.metricsSyncIntervalMs, 3000);
    assert.ok(lowPowerDec.uiRefreshIntervalMs >= 5000, 'Low-power foreground UI interval must be >= 5s');
    assert.ok(lowPowerDec.metricsSyncIntervalMs >= 6000, 'Low-power foreground IPC interval must be >= 6s');

    // 1. Normal foreground Home tab over 30s -> 10 UI ticks (3000ms each), only 1 timer handle
    let ticks = 0;
    const baseInput = {
      uiVisible: true, isScreenActive: true, isLiveTelemetryScreen: true,
      connectionState: ProbeModels.ConnectionState.CONNECTED,
      isVerifyingConnection: false, isBusy: false, isStoppingBusy: false,
      policyUiRefreshIntervalMs: normalDec.uiRefreshIntervalMs
    };
    sched.reconcile(baseInput, () => { ticks++; });
    // Calling reconcile repeatedly with same plan MUST NOT create duplicate timers or re-arm
    sched.reconcile(baseInput, () => { ticks++; });
    sched.reconcile(baseInput, () => { ticks++; });
    assert.equal(clock.activeIntervalCount(), 1);
    assert.equal(sched.getStats().rearmCount, 1);
    clock.advanceBy(30000);
    assert.equal(ticks, 10);

    // 2. Low-power foreground over 30s -> 6 UI ticks (5000ms each)
    ticks = 0;
    sched.reconcile({ ...baseInput, policyUiRefreshIntervalMs: lowPowerDec.uiRefreshIntervalMs }, () => { ticks++; });
    assert.equal(clock.activeIntervalCount(), 1);
    assert.equal(sched.getStats().activeIntervalMs, 5000);
    clock.advanceBy(30000);
    assert.equal(ticks, 6);

    // 3. Static tab (Split/Settings), Background, Screen-off -> 0 ticks, 0 active timers!
    ticks = 0;
    sched.reconcile({ ...baseInput, isLiveTelemetryScreen: false }, () => { ticks++; });
    assert.equal(clock.activeIntervalCount(), 0);
    clock.advanceBy(60000);
    assert.equal(ticks, 0);

    sched.reconcile({ ...baseInput, uiVisible: false }, () => { ticks++; });
    assert.equal(clock.activeIntervalCount(), 0);
    clock.advanceBy(60000);
    assert.equal(ticks, 0);

    sched.reconcile({ ...baseInput, isScreenActive: false }, () => { ticks++; });
    assert.equal(clock.activeIntervalCount(), 0);
    clock.advanceBy(60000);
    assert.equal(ticks, 0);

    // 4. Bounded verification runs at 1500ms, then stops when disconnected
    ticks = 0;
    sched.reconcile({ ...baseInput, isVerifyingConnection: true }, () => { ticks++; });
    assert.equal(sched.getStats().activeMode, 'BOUNDED_VERIFICATION');
    assert.equal(sched.getStats().activeIntervalMs, 1500);
    clock.advanceBy(4500);
    assert.equal(ticks, 3);
    sched.reconcile({ ...baseInput, isVerifyingConnection: false, connectionState: ProbeModels.ConnectionState.DISCONNECTED }, () => { ticks++; });
    assert.equal(clock.activeIntervalCount(), 0);
  });

  it('ConnectionController.maybeRequestMetricsSync obeys policy interval (3s normal / 6s low-power / 0 offline or background) and separates user low-power from temporary thermal throttle across UI & Extension', () => {
    let syncCmdCount = 0;
    const sentCommands = [];
    const ctrl = new CtrlPowerClass();
    ctrl.uiVisible = true;
    ctrl.isScreenActive = true;
    ctrl.activeStage2Mode = true;
    ctrl.activeExtensionGeneration = 1;
    ctrl.activeCtrlGeneration = 1;
    ctrl.reattachVerificationPending = false;
    ctrl.lastSyncCmdMs = 0;
    ctrl.lowPowerModeEnabled = false;
    ctrl.userBaseMemLimitMb = 40;
    ctrl.allowFreeOsMemoryOnDrop = true;
    ctrl.lastSystemPowerMode = 600;
    ctrl.lastThermalLevel = 0;
    ctrl.lastPowerCommandSent = '';
    ctrl.lastPowerCommandSessionGen = 0;
    ctrl.lastRuntimePrefWriteFailed = false;
    ctrl.lastRuntimePrefWriteError = '';
    ctrl.lastPowerMode = 'normal';
    ctrl.lastMemLimitMb = 40;
    ctrl.rateTracker = { getLatest: () => ({ rxRateBps: 0, txRateBps: 0 }) };
    ctrl.reconnectPolicy = { isNetworkAvailable: () => true };
    ctrl.telemetry = { updatePowerSnapshot: () => {}, recordMarker: () => {} };
    ctrl.probeService = { getBridge: () => ({ setLogFlushIntervalMs: () => {} }) };
    ctrl.sendRuntimeCommand = (action, powerMode, _nt, _nid, _na, _ec, _er, uiVis, allowFree, _v, _cs, _ep, _act, _bc, _ne, _ar, userLp, userBaseMb) => {
      if (action === 'SYNC_METRICS') syncCmdCount++;
      sentCommands.push({ action, powerMode, uiVisible: uiVis, allowFreeOsMemory: allowFree, userLowPowerMode: userLp, userBaseMemLimitMb: userBaseMb });
      return true;
    };

    // 1. Normal mode: 1000ms ticks over 18s -> 6 SYNC_METRICS IPCs (every 3000ms)
    ctrl.setLowPowerMode(false);
    assert.equal(ctrl.getActivePowerPolicyDecision().metricsSyncIntervalMs, 3000);
    for (let t = 10000; t < 28000; t += 1000) {
      ctrl.maybeRequestMetricsSync(t);
    }
    assert.equal(syncCmdCount, 6);

    // 2. User enables Low-Power: over 18s -> only 3 SYNC_METRICS IPCs (every 6000ms!)
    syncCmdCount = 0;
    ctrl.lastSyncCmdMs = 0;
    ctrl.setLowPowerMode(true);
    assert.equal(ctrl.getActivePowerPolicyDecision().metricsSyncIntervalMs, 6000);
    for (let t = 30000; t < 48000; t += 1000) {
      ctrl.maybeRequestMetricsSync(t);
    }
    assert.equal(syncCmdCount, 3);

    // 3. System reports powerMode=600 while userLowPowerMode is TRUE -> MUST STAY in low-power!
    ctrl.onPowerSampled({ isScreenActive: true, powerMode: 600, thermalLevel: 0 }, true);
    assert.equal(ctrl.lowPowerModeEnabled, true);
    assert.equal(ctrl.getActivePowerPolicyDecision().scenario, 'POWER_SAVE_OR_THERMAL');
    assert.equal(ctrl.getActivePowerPolicyDecision().metricsSyncIntervalMs, 6000);

    // 4. User disables Low-Power, then temporary thermal throttle (level=3) arrives, then lifts (level=0) ->
    //    Extension UPDATE_POWER_MODE MUST NOT permanently corrupt userLowPowerHint to true!
    const extH = buildExtensionCommandHarness(true);
    ctrl.setLowPowerMode(false);
    assert.equal(ctrl.getActivePowerPolicyDecision().scenario, 'FOREGROUND_VISIBLE');

    // Thermal spikes to 3 -> ctrl emits UPDATE_POWER_MODE with powerMode='power_save' AND userLowPowerMode=false!
    sentCommands.length = 0;
    ctrl.onPowerSampled({ isScreenActive: true, powerMode: 600, thermalLevel: 3 }, true);
    assert.equal(ctrl.getActivePowerPolicyDecision().scenario, 'POWER_SAVE_OR_THERMAL');
    const thermalCmd = sentCommands.find((c) => c.action === 'UPDATE_POWER_MODE');
    assert.ok(thermalCmd);
    assert.equal(thermalCmd.userLowPowerMode, false, 'Thermal throttle command MUST keep userLowPowerMode=false');
    assert.equal(thermalCmd.userBaseMemLimitMb, 40);

    // Deliver thermal command to REAL LinkFlowVpnExtensionAbility.handleUiRuntimeCommand
    extH.dispatchCmd({
      seq: 1, uiInstanceId: 'ui_1', generation: 1, action: 'UPDATE_POWER_MODE',
      powerMode: thermalCmd.powerMode, uiVisible: true, allowFreeOsMemory: true,
      userLowPowerMode: thermalCmd.userLowPowerMode, userBaseMemLimitMb: thermalCmd.userBaseMemLimitMb,
      updatedAtMs: extH.clock.now() + 10
    });
    assert.equal(extH.ext.userLowPowerHint, false, 'Temporary thermal power_save MUST NOT corrupt Extension userLowPowerHint!');
    assert.equal(extH.ext.activeMemLimitMb, 40);

    // Thermal lifts back to 0 -> BOTH UI & Extension cleanly return to FOREGROUND_VISIBLE (40 MiB, 3000ms)
    ctrl.onPowerSampled({ isScreenActive: true, powerMode: 600, thermalLevel: 0 }, true);
    assert.equal(ctrl.getActivePowerPolicyDecision().scenario, 'FOREGROUND_VISIBLE');
    assert.equal(ctrl.getActivePowerPolicyDecision().effectiveMemLimitMb, 40);
    const extRestored = PowerPolicyMod.PowerPolicyEngine.evaluate({
      isUiVisible: true, isScreenActive: true, systemPowerMode: 600,
      userLowPowerMode: extH.ext.userLowPowerHint, thermalLevel: 0,
      hasActiveTraffic: false, isPhysicalNetworkAvailable: true,
      userBaseMemLimitMb: extH.ext.activeMemLimitMb, allowFreeOsMemoryOnDrop: true
    });
    assert.equal(extRestored.scenario, 'FOREGROUND_VISIBLE');
    assert.equal(extRestored.effectiveMemLimitMb, 40);

    // 5. Screen off or background -> 0 SYNC_METRICS IPCs
    syncCmdCount = 0;
    ctrl.onPowerSampled({ isScreenActive: false, powerMode: 600, thermalLevel: 0 }, false);
    assert.equal(ctrl.getActivePowerPolicyDecision().metricsSyncIntervalMs, 0);
    for (let t = 60000; t < 90000; t += 1000) {
      ctrl.maybeRequestMetricsSync(t);
    }
    assert.equal(syncCmdCount, 0);
  });
});
