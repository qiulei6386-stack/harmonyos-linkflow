import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { after, before, describe, it } from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

function readEts(rel) {
  return fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
}

function transpileFile(relPath, outDir, visited) {
  const norm = relPath.replace(/\\/g, '/').replace(/\.ets$/, '');
  if (visited.has(norm)) return;
  visited.add(norm);
  const srcPath = path.join(ETS_ROOT, `${norm}.ets`);
  let code = fs.readFileSync(srcPath, 'utf8');
  code = code.replace(/(from\s+['"])(\.[^'"]+)(['"])/g, (_, pre, spec, post) => {
    const targetRel = path.posix.normalize(path.posix.join(path.posix.dirname(norm), spec));
    transpileFile(targetRel, outDir, visited);
    return `${pre}${spec}.mjs${post}`;
  });
  const js = stripTypeScriptTypes(code, { mode: 'transform' });
  const dstPath = path.join(outDir, `${norm}.mjs`);
  fs.mkdirSync(path.dirname(dstPath), { recursive: true });
  fs.writeFileSync(dstPath, js, 'utf8');
}

class MemoryStorage {
  constructor() {
    this.files = new Map();
    this.failWrites = false;
  }
  readText(key) { return this.files.has(key) ? this.files.get(key) : null; }
  writeTextAtomic(key, content) {
    if (this.failWrites) return false;
    this.files.set(key, content);
    return true;
  }
  remove(key) { this.files.delete(key); return true; }
  exists(key) { return this.files.has(key); }
}

let tmpDir;
let SmartNodeMod;
let BatchMod;
let AppSettingsMod;
let ProfileStoreMod;
let LocaleMod;

function mkMeta(id, name, overrides = {}) {
  return {
    profileId: id,
    name,
    regionTag: 'HK',
    protocol: 'vless',
    maskedServer: '198.51.x.x',
    serverPort: 443,
    tlsEnabled: true,
    hasReality: false,
    utlsFingerprint: 'chrome',
    flow: '',
    cipherMethod: '',
    alterId: 0,
    dedupHash: `h_${id}`,
    sourceId: 'sub_1',
    sourceKind: 'share_uri',
    createdAtMs: 1000,
    updatedAtMs: 1000,
    lastUsedAtMs: 1000,
    lastVerifiedLatencyMs: -1,
    lastVerifiedCheckedAtMs: 0,
    lastLatencyCheckedAtMs: 0,
    lastLatencyReachable: null,
    lastLatencySource: undefined,
    lastTcpLatencyMs: -1,
    lastTcpCheckedAtMs: 0,
    lastTcpReachable: null,
    lastTcpTimedOut: false,
    ...overrides
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-night19-f8-'));
  const visited = new Set();
  for (const rel of [
    'core/SmartNodeSelector',
    'core/BatchLatencyTestCoordinator',
    'core/AppSettingsStore',
    'core/ProfileStore',
    'core/LocaleManager'
  ]) {
    transpileFile(rel, tmpDir, visited);
  }
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, `${rel}.mjs`)).href);
  SmartNodeMod = await load('core/SmartNodeSelector');
  BatchMod = await load('core/BatchLatencyTestCoordinator');
  AppSettingsMod = await load('core/AppSettingsStore');
  ProfileStoreMod = await load('core/ProfileStore');
  LocaleMod = await load('core/LocaleManager');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Daily Feature 8: Smart fastest usable node selection', () => {
  it('prefers fresh end-to-end verified success over faster TCP-only port reachability and never labels TCP as end-to-end usable', () => {
    const now = 1_770_000_000_000;
    const nodes = [
      // Faster TCP-only port check (20ms), NOT end-to-end verified!
      mkMeta('tcp_fast', 'TCP-Fast', {
        lastTcpLatencyMs: 20,
        lastTcpCheckedAtMs: now - 30_000,
        lastTcpReachable: true
      }),
      // Fresh end-to-end verified success (65ms) -> MUST win over TCP-only 20ms!
      mkMeta('e2e_ok', 'E2E-Verified', {
        lastVerifiedLatencyMs: 65,
        lastVerifiedCheckedAtMs: now - 120_000,
        lastLatencyCheckedAtMs: now - 120_000,
        lastLatencyReachable: true,
        lastLatencySource: 'tunnel_verified'
      }),
      // Stale verified (30ms, 2 hours ago) -> separated as stale_verified
      mkMeta('stale_ver', 'Stale-Verified', {
        lastVerifiedLatencyMs: 30,
        lastVerifiedCheckedAtMs: now - 2 * 3600_000,
        lastLatencyCheckedAtMs: now - 2 * 3600_000,
        lastLatencyReachable: true,
        lastLatencySource: 'tunnel_verified'
      }),
      // Timeout -> separated as timeout
      mkMeta('to_node', 'Timeout-Node', {
        lastTcpLatencyMs: -1,
        lastTcpCheckedAtMs: now - 10_000,
        lastTcpReachable: false,
        lastTcpTimedOut: true
      }),
      // Hard failed -> separated as failed
      mkMeta('fail_node', 'Failed-Node', {
        lastTcpLatencyMs: -1,
        lastTcpCheckedAtMs: now - 10_000,
        lastTcpReachable: false,
        lastTcpTimedOut: false
      })
    ];

    const dec = SmartNodeMod.SmartNodeSelector.selectBestNode(nodes, 'tcp_fast', false, ['ded_x'], now);
    assert.equal(dec.ok, true);
    assert.equal(dec.recommendedProfileId, 'e2e_ok');
    assert.equal(dec.recommendedTier, 'fresh_verified');
    assert.equal(dec.endToEndVerified, true);
    assert.equal(dec.preservedDedicatedBindingCount, 1);
    assert.equal(dec.summaryCounts.freshVerifiedCount, 1);
    assert.equal(dec.summaryCounts.freshTcpOnlyCount, 1);
    assert.equal(dec.summaryCounts.staleCount, 1);
    assert.equal(dec.summaryCounts.timeoutCount, 1);
    assert.equal(dec.summaryCounts.failedCount, 1);

    // When ONLY TCP-reachable nodes exist, endToEndVerified MUST be false!
    const tcpOnlyDec = SmartNodeMod.SmartNodeSelector.selectBestNode([nodes[0], nodes[3], nodes[4]], '', false, [], now);
    assert.equal(tcpOnlyDec.ok, true);
    assert.equal(tcpOnlyDec.recommendedProfileId, 'tcp_fast');
    assert.equal(tcpOnlyDec.recommendedTier, 'fresh_tcp_only');
    assert.equal(tcpOnlyDec.endToEndVerified, false, 'TCP port reachable MUST NEVER be marked end-to-end usable');
  });

  it('never overrides a pinned current node and separates newer failure over older verified success', () => {
    const now = 1_770_000_000_000;
    const nodes = [
      mkMeta('cur_pin', 'Pinned-Current', {
        lastVerifiedLatencyMs: 220,
        lastVerifiedCheckedAtMs: now - 60_000,
        lastLatencyReachable: true,
        lastLatencySource: 'tunnel_verified'
      }),
      mkMeta('faster_node', 'Faster-Node', {
        lastVerifiedLatencyMs: 25,
        lastVerifiedCheckedAtMs: now - 30_000,
        lastLatencyReachable: true,
        lastLatencySource: 'tunnel_verified'
      }),
      // Older verified 15ms but NEWER TCP timeout -> MUST NOT be selected!
      mkMeta('broken_now', 'Broken-Now', {
        lastVerifiedLatencyMs: 15,
        lastVerifiedCheckedAtMs: now - 300_000,
        lastLatencyCheckedAtMs: now - 300_000,
        lastLatencyReachable: true,
        lastLatencySource: 'tunnel_verified',
        lastTcpLatencyMs: -1,
        lastTcpCheckedAtMs: now - 5_000,
        lastTcpReachable: false,
        lastTcpTimedOut: true
      })
    ];

    const pinnedDec = SmartNodeMod.SmartNodeSelector.selectBestNode(nodes, 'cur_pin', true, ['ded_1', 'ded_2'], now);
    assert.equal(pinnedDec.ok, false);
    assert.equal(pinnedDec.blockedByPin, true);
    assert.equal(pinnedDec.blockedReasonCode, 'PINNED_CURRENT_NODE');
    assert.equal(pinnedDec.recommendedProfileId, 'cur_pin');
    assert.equal(pinnedDec.preservedDedicatedBindingCount, 2);

    // Unpinned: faster_node wins, broken_now is classified as timeout (not fresh_verified!)
    const unpinnedDec = SmartNodeMod.SmartNodeSelector.selectBestNode(nodes, 'cur_pin', false, ['ded_1'], now);
    assert.equal(unpinnedDec.ok, true);
    assert.equal(unpinnedDec.recommendedProfileId, 'faster_node');
    const brokenEval = unpinnedDec.evaluations.find((e) => e.profileId === 'broken_now');
    assert.equal(brokenEval.tier, 'timeout');
    assert.equal(brokenEval.selectable, false);
  });

  it('enforces bounded concurrency, debounce, offline safety, and cancellation discarding late probe returns', async () => {
    let fakeNow = 1_770_000_000_000;
    const sharedBatch = new BatchMod.BatchLatencyTestCoordinator(2, () => fakeNow);
    const coord = new SmartNodeMod.SmartNodeSelectionCoordinator(sharedBatch, () => fakeNow, 3000);
    const nodes = [
      mkMeta('n1', 'Node-1'),
      mkMeta('n2', 'Node-2'),
      mkMeta('n3', 'Node-3'),
      mkMeta('n4', 'Node-4')
    ];

    // Offline without fresh verified record -> zero probe calls, returns OFFLINE
    let probeCalls = 0;
    const offDec = await coord.runSmartSelection(
      {
        candidates: nodes,
        currentSelectedId: 'n1',
        pinnedCurrentNode: false,
        dedicatedBindingProfileIds: [],
        isPhysicalOnline: false,
        probeIfNoFreshRecord: true
      },
      async () => { probeCalls += 1; return { reachable: true, latencyMs: 50 }; }
    );
    assert.equal(offDec.blockedReasonCode, 'OFFLINE');
    assert.equal(probeCalls, 0);

    // Start online bounded run (concurrency <= 2), then cancel mid-flight!
    const measured = [];
    const resolvers = [];
    const run1 = coord.runSmartSelection(
      {
        candidates: nodes,
        currentSelectedId: 'n1',
        pinnedCurrentNode: false,
        dedicatedBindingProfileIds: ['ded_y'],
        isPhysicalOnline: true,
        probeIfNoFreshRecord: true
      },
      (pid, _runId, token) => new Promise((resolve) => {
        probeCalls += 1;
        token.onCancel(() => resolve({ reachable: false, latencyMs: -1 }));
        resolvers.push(() => resolve({ reachable: true, latencyMs: 40 }));
      }),
      (pid) => measured.push(pid)
    );
    await Promise.resolve();
    assert.equal(sharedBatch.getPeakGlobalConcurrencyObserved(), 2, 'concurrency strictly bounded');

    // Concurrent rapid call while running -> DEBOUNCED
    const debounced = await coord.runSmartSelection(
      {
        candidates: nodes,
        currentSelectedId: 'n1',
        pinnedCurrentNode: false,
        dedicatedBindingProfileIds: [],
        isPhysicalOnline: true,
        probeIfNoFreshRecord: true
      },
      async () => ({ reachable: true, latencyMs: 10 })
    );
    assert.equal(debounced.blockedReasonCode, 'DEBOUNCED');

    // Cancel run1 -> returns CANCELLED and discards late results
    coord.cancel('user_cancelled');
    const cancelledDec = await run1;
    assert.equal(cancelledDec.blockedReasonCode, 'CANCELLED');
    assert.equal(measured.length, 0);

    // Run again after cancel (debounce bypassed when prior was cancelled) -> n3 wins TCP-only
    const winDec = await coord.runSmartSelection(
      {
        candidates: nodes,
        currentSelectedId: 'n1',
        pinnedCurrentNode: false,
        dedicatedBindingProfileIds: ['ded_y'],
        isPhysicalOnline: true,
        probeIfNoFreshRecord: true
      },
      async (pid) => {
        if (pid === 'n1') return { reachable: false, latencyMs: -1, timedOut: true };
        if (pid === 'n2') return { reachable: false, latencyMs: -1, timedOut: false };
        if (pid === 'n3') return { reachable: true, latencyMs: 38 };
        return { reachable: true, latencyMs: 92 };
      }
    );
    assert.equal(winDec.ok, true);
    assert.equal(winDec.recommendedProfileId, 'n3');
    assert.equal(winDec.recommendedTier, 'fresh_tcp_only');
    assert.equal(winDec.endToEndVerified, false);
    assert.equal(winDec.summaryCounts.timeoutCount, 1);
    assert.equal(winDec.summaryCounts.failedCount, 1);
    assert.equal(winDec.preservedDedicatedBindingCount, 1);

    // Immediate second call within 3000ms debounce window -> DEBOUNCED
    fakeNow += 500;
    const rapidDebounced = await coord.runSmartSelection(
      {
        candidates: nodes,
        currentSelectedId: 'n3',
        pinnedCurrentNode: false,
        dedicatedBindingProfileIds: [],
        isPhysicalOnline: true,
        probeIfNoFreshRecord: true
      },
      async () => ({ reachable: true, latencyMs: 10 })
    );
    assert.equal(rapidDebounced.blockedReasonCode, 'DEBOUNCED');
  });

  it('migrates AppSettingsStore opt-in preference (default OFF) with write-failure rollback and wires ArkUI/i18n cleanly', () => {
    const storage = new MemoryStorage();
    // Legacy v2 doc without smartFastestAutoOnManualConnect -> defaults to false!
    storage.writeTextAtomic('linkflow_settings_v1.json', JSON.stringify({
      schemaVersion: 2,
      allowBackgroundRun: true,
      lowPowerModeEnabled: true,
      autoReconnectOnNetworkSwitch: true,
      allowFreeOsMemoryOnDrop: true,
      mtu: 1400,
      themePreference: 'system',
      themeMode: 'dark',
      updatedAtMs: 100
    }));
    const store = new AppSettingsMod.AppSettingsStore(storage);
    assert.equal(store.getSnapshot().smartFastestAutoOnManualConnect, false, 'default OFF');

    const okRes = store.setSmartFastestAutoOnManualConnectDetailed(true);
    assert.equal(okRes.ok, true);
    assert.equal(okRes.snapshot.smartFastestAutoOnManualConnect, true);

    storage.failWrites = true;
    const failRes = store.setSmartFastestAutoOnManualConnectDetailed(false);
    assert.equal(failRes.ok, false);
    assert.equal(failRes.snapshot.smartFastestAutoOnManualConnect, true, 'rolled back on persist failure');

    // All 3 locales contain complete non-empty Item 8 strings
    for (const loc of ['zh-Hans', 'zh-Hant', 'en']) {
      const b = LocaleMod.LocaleManager.getBundle(loc);
      for (const k of [
        'smartPickFastestBtn', 'smartPickCancelBtn', 'smartPickBlockedByPin',
        'smartPickResultVerified', 'smartPickResultTcpOnly', 'smartPickNoUsable',
        'smartPickOptInTitle', 'smartPickOptInDesc'
      ]) {
        assert.ok(typeof b[k] === 'string' && b[k].length > 0, `${loc}.${k}`);
      }
    }

    // ArkUI entry points & Index wiring exist
    assert.ok(readEts('ui/ProfilesTabView.ets').includes('onSmartPickFastestNode'));
    assert.ok(readEts('ui/SettingsTabView.ets').includes('onToggleSmartFastestOptIn'));
    assert.ok(readEts('pages/Index.ets').includes('handleSmartPickFastestNode'));
  });
});
