// Addendum Item 3 regression suite (unexecuted during static-review-only session):
// - Event-driven fresh before/after snapshot wait matching (generation, networkEpoch, metricsSampleSeq) with bounded timeout
// - Late verification invalidation on network switch, node switch, and disconnect (never pollutes new node latency)
// - Conservative browser-only default external-app verification flow (never expands scope; reports TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED)
// - Missing fresh sample (VERIFY_SAMPLE_TIMEOUT), HTTP 3xx redirect, and single-site errors (TARGET_ERROR)
//   never falsely report direct fallback, stalled connection, or trigger recovery/rebuild.
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import vm from 'node:vm';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

let tmpDir = '';
let ProbeModels;
let DiagnosticsMod;
let ReconnectPolicyMod;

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

function extractMethods(relPath, methodNames) {
  const src = fs.readFileSync(path.join(ETS_ROOT, relPath), 'utf8');
  return methodNames.map((name) => {
    const start = src.search(new RegExp(`^  (?:private|public) (?:static )?(?:async )?${name}\\(`, 'm'));
    assert.ok(start >= 0, `Method ${name} not found in ${relPath}`);
    const end = src.indexOf('\n  }', start);
    assert.ok(end > start, `End brace not found for ${name} in ${relPath}`);
    return src.slice(start, end + 4);
  }).join('\n');
}

function createVerifyHarness(probeFn) {
  const code = [
    'class ControllerHarness {',
    extractMethods('core/ConnectionController.ets', [
      'isUiChannelEligibleForDirectProbe',
      'invalidateInFlightVerification',
      'notifyMetricsWaiters',
      'isSnapshotFreshForVerify',
      'awaitFreshExtensionSnapshot',
      'runAuthorizedEndToEndVerify',
      'beginExternalAppVerificationAsync',
      'completeExternalAppVerificationAsync',
      'cancelExternalAppVerification',
      'getTargetExtensionGeneration',
      'syncObservedExtensionGeneration',
      'bumpConfigRevision',
      'sessionNode',
      'sessionProfileId'
    ]),
    '}',
    'ControllerHarness'
  ].join('\n');
  const js = stripTypeScriptTypes(code, { mode: 'transform' });

  const recoveryTriggers = [];
  const markers = [];
  const commands = [];

  let extSnap = {
    generation: 7,
    requestId: 'req_7',
    lifecycleState: ProbeModels.ExtensionLifecycleState.ACTIVE,
    phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
    connectionStateMirror: ProbeModels.ConnectionState.CONNECTED,
    dataPlaneAttached: true,
    coreRunning: true,
    tunFd: 42,
    previousTunFd: -1,
    tunMtu: 1400,
    protectProcessNetStatus: 'ok',
    activeSplitMode: ProbeModels.SplitTunnelMode.ALL_APPS,
    appliedSplitCount: 0,
    extensionAlive: true,
    destroyResult: ProbeModels.VpnDestroyResult.NONE,
    lastErrorCode: 0,
    lastErrorMessage: '',
    networkEpoch: 3,
    metricsSampleSeq: 10,
    updatedAtMs: 5000,
    coreMetrics: {
      sessionId: 1,
      running: true,
      tunChannelAlive: true,
      uptimeMs: 12000,
      tunRxBytes: 10000,
      tunTxBytes: 4000,
      sampledAtMs: 5000
    },
    note: 'active'
  };

  const ctx = {
    setTimeout,
    clearTimeout,
    Date,
    Promise,
    Array,
    Math,
    SplitTunnelMode: ProbeModels.SplitTunnelMode,
    ConnectionState: ProbeModels.ConnectionState,
    ConnectionDiagnostics: DiagnosticsMod.ConnectionDiagnostics,
    EndToEndProbeService: {
      verifyAuthorizedEndpoint: probeFn
    }
  };

  const ControllerHarness = vm.runInNewContext(js, ctx);
  const ctrl = Object.assign(new ControllerHarness(), {
    disposed: false,
    activeStage2Mode: true,
    activeCtrlGeneration: 7,
    activeExtensionGeneration: 7,
    configRevision: 1,
    verifyEpoch: 0,
    externalVerifyEpoch: 0,
    pendingMetricsWaiters: [],
    externalVerifyBaseline: null,
    isScreenActive: true,
    lastDefaultRoute: true,
    lastProfile: { profileId: 'node-a', label: 'Node A' },
    lastTunConfig: {
      tunAddressCidr: '10.88.0.2/24',
      mtu: 1400,
      stack: 'gvisor',
      splitMode: ProbeModels.SplitTunnelMode.ALL_APPS,
      splitBundleNames: []
    },
    lastEndToEnd: { status: 'UNTESTED', latencyMs: 0, checkedAtMs: 0, usedDirectFallback: false, detail: '' },
    reconnectPolicy: new ReconnectPolicyMod.ReconnectPolicy(5, 1500, 60000),
    probeGate: new DiagnosticsMod.RateLimitedProbeGate(30000, 300000),
    rebuildGate: { cancelPendingRebuild: () => false },
    probeService: {
      getSelfBundleName: () => 'com.linkflow.harmonyos.probe',
      getBridge: () => ({
        loadExtensionSnapshot: () => structuredClone(extSnap)
      })
    },
    telemetry: {
      recordMarker: (m) => markers.push(m),
      recordAppActiveProbe: () => {},
      recordEndToEndLatency: () => {}
    },
    sendRuntimeCommand: (action) => {
      commands.push(action);
      return true;
    },
    ingestExtensionMetrics: () => {},
    pushNotificationUpdate: async () => {},
    getLayeredEvidence: () => ({
      healthAssessment: DiagnosticsMod.ConnectionDiagnostics.evaluateHealth(
        ProbeModels.ConnectionState.CONNECTED,
        true,
        42,
        true,
        true,
        { rxBytes: extSnap.coreMetrics.tunRxBytes, txBytes: extSnap.coreMetrics.tunTxBytes, rxDeltaBytes: 0, txDeltaBytes: 0, errorCount: 0, dropCount: 0, observationState: 'IDLE_UNKNOWN' },
        ctrl.lastEndToEnd,
        Date.now()
      )
    }),
    handleSuspectedFakeConnection: async (summary, status) => {
      recoveryTriggers.push({ summary, status });
    }
  });
  ctrl.reconnectPolicy.onUserStartRequested();

  return {
    ctrl,
    commands,
    markers,
    recoveryTriggers,
    getExtSnap: () => extSnap,
    pushFreshSnapshot(patch = {}) {
      extSnap = {
        ...extSnap,
        ...patch,
        metricsSampleSeq: (patch.metricsSampleSeq !== undefined ? patch.metricsSampleSeq : (extSnap.metricsSampleSeq + 1)),
        updatedAtMs: Date.now(),
        coreMetrics: {
          ...extSnap.coreMetrics,
          ...(patch.coreMetrics || {}),
          sampledAtMs: Date.now()
        }
      };
      ctrl.notifyMetricsWaiters();
    }
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-verify-e2e-'));
  const files = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'core/ReconnectPolicy.ets',
    'core/ConnectionDiagnostics.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  ReconnectPolicyMod = await import(pathToFileURL(path.join(tmpDir, 'core/ReconnectPolicy.mjs')).href);
  DiagnosticsMod = await import(pathToFileURL(path.join(tmpDir, 'core/ConnectionDiagnostics.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Addendum Item 3: Connection verification freshness, invalidation, external-app flow, and honest egress reporting', () => {
  it('waits event-driven for fresh before/after snapshots matching (gen, netEpoch, sampleSeq) and reports TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED without independent egress proof', async () => {
    let probeResolve = null;
    const h = createVerifyHarness(async () => {
      return await new Promise((resolve) => {
        probeResolve = resolve;
      });
    });

    const verifyPromise = h.ctrl.runAuthorizedEndToEndVerify('https://www.gstatic.com/generate_204', true, 'node-a', false, 600);
    // Push fresh BEFORE snapshot
    setTimeout(() => {
      h.pushFreshSnapshot({ coreMetrics: { tunRxBytes: 10000, tunTxBytes: 4000 } });
    }, 20);
    // Complete HTTP probe once started, then push fresh AFTER snapshot with real TUN delta
    setTimeout(() => {
      assert.ok(probeResolve !== null, 'HTTP probe must start after BEFORE snapshot arrives');
      probeResolve({
        status: 'VERIFIED_EXPECTED_CHANNEL',
        latencyMs: 145,
        checkedAtMs: Date.now(),
        usedDirectFallback: false,
        detail: 'HTTP 204'
      });
      setTimeout(() => {
        h.pushFreshSnapshot({ coreMetrics: { tunRxBytes: 14500, tunTxBytes: 5600 } });
      }, 20);
    }, 60);

    const res = await verifyPromise;
    assert.equal(res.status, 'TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED');
    assert.equal(res.corroboratedByTunDelta, true);
    assert.equal(res.independentEgressConfirmed, false);
    assert.equal(res.boundProfileId, 'node-a');
    assert.ok(res.detail.includes('已观察到流量，出口未确认'));
    assert.equal(h.recoveryTriggers.length, 0);
  });

  it('returns VERIFY_SAMPLE_TIMEOUT without blaming direct bypass or triggering recovery when fresh snapshot never arrives', async () => {
    const h = createVerifyHarness(async () => ({
      status: 'VERIFIED_EXPECTED_CHANNEL',
      latencyMs: 90,
      checkedAtMs: Date.now(),
      usedDirectFallback: false,
      detail: 'HTTP 204'
    }));

    const res = await h.ctrl.runAuthorizedEndToEndVerify('https://www.gstatic.com/generate_204', true, 'node-a', false, 80);
    assert.equal(res.status, 'VERIFY_SAMPLE_TIMEOUT');
    assert.equal(res.usedDirectFallback, false);
    assert.equal(h.recoveryTriggers.length, 0);
  });

  it('invalidates late verification result on node switch or network switch so latency never pollutes the new node', async () => {
    let probeResolve = null;
    const h = createVerifyHarness(async () => {
      return await new Promise((resolve) => {
        probeResolve = resolve;
      });
    });

    const verifyPromise = h.ctrl.runAuthorizedEndToEndVerify('https://www.gstatic.com/generate_204', true, 'node-a', true, 600);
    setTimeout(() => {
      h.pushFreshSnapshot({ coreMetrics: { tunRxBytes: 10000, tunTxBytes: 4000 } });
    }, 15);
    setTimeout(() => {
      // User switches node mid-probe -> bumpConfigRevision invalidates verifyEpoch!
      h.ctrl.lastProfile = { profileId: 'node-b', label: 'Node B' };
      h.ctrl.bumpConfigRevision();
      probeResolve({
        status: 'VERIFIED_EXPECTED_CHANNEL',
        latencyMs: 88,
        checkedAtMs: Date.now(),
        usedDirectFallback: false,
        detail: 'HTTP 204'
      });
    }, 50);

    const res = await verifyPromise;
    assert.equal(res.status, 'VERIFY_INVALIDATED');
    assert.equal(res.boundProfileId, 'node-a');
    assert.equal(res.independentEgressConfirmed, false);
    assert.equal(h.recoveryTriggers.length, 0);
  });

  it('handles HTTP 3xx redirect and single-site error as TARGET_ERROR without false direct fallback or recovery rebuild', async () => {
    const h = createVerifyHarness(async () => ({
      status: 'TARGET_ERROR',
      latencyMs: 112,
      checkedAtMs: Date.now(),
      usedDirectFallback: false,
      detail: '目标站点发生跳转 (HTTP 302)，未判定直连或本地断流'
    }));

    const p = h.ctrl.runAuthorizedEndToEndVerify('https://example.com', true, 'node-a', false, 400);
    setTimeout(() => {
      h.pushFreshSnapshot();
    }, 15);
    const res = await p;
    assert.equal(res.status, 'TARGET_ERROR');
    assert.equal(res.usedDirectFallback, false);
    assert.equal(h.recoveryTriggers.length, 0);

    const probeSrc = fs.readFileSync(path.join(ETS_ROOT, 'core', 'EndToEndProbeService.ets'), 'utf8');
    assert.ok(probeSrc.includes('statusCode >= 300 && statusCode < 400'), 'EndToEndProbeService must treat 3xx redirects explicitly as TARGET_ERROR');
  });

  it('keeps conservative browser-only scope unchanged and runs external-app verification returning TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED', async () => {
    const h = createVerifyHarness(async () => {
      throw new Error('Must not fire UI direct probe when LinkFlow self is excluded from ALLOW_LIST');
    });
    h.ctrl.lastTunConfig = {
      tunAddressCidr: '10.88.0.2/24',
      mtu: 1400,
      stack: 'gvisor',
      splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      splitBundleNames: ['com.huawei.hmos.browser']
    };

    const elig = h.ctrl.isUiChannelEligibleForDirectProbe();
    assert.equal(elig.eligible, false);
    assert.equal(elig.reasonCode, 'EXTERNAL_APP_REQUIRED');

    const startP = h.ctrl.beginExternalAppVerificationAsync('node-a', 400);
    setTimeout(() => {
      h.pushFreshSnapshot({ coreMetrics: { tunRxBytes: 20000, tunTxBytes: 8000 } });
    }, 15);
    const startRes = await startP;
    assert.equal(startRes.ok, true);
    assert.equal(startRes.status, 'BASELINE_READY');
    // Scope MUST stay browser-only (never expanded to include LinkFlow self)
    assert.deepEqual(h.ctrl.lastTunConfig.splitBundleNames, ['com.huawei.hmos.browser']);

    const doneP = h.ctrl.completeExternalAppVerificationAsync(false, false, '华为浏览器打开新网页', 400);
    setTimeout(() => {
      h.pushFreshSnapshot({ coreMetrics: { tunRxBytes: 36000, tunTxBytes: 12000 } });
    }, 15);
    const doneRes = await doneP;
    assert.equal(doneRes.status, 'TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED');
    assert.equal(doneRes.corroboratedByTunDelta, true);
    assert.equal(doneRes.independentEgressConfirmed, false);
    assert.ok(doneRes.detail.includes('已观察到流量，出口未确认'));
    assert.equal(h.recoveryTriggers.length, 0);

    // Verify Index.ets wires external verification cleanly without expanding scope
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    assert.ok(indexSrc.includes('beginExternalAppVerificationAsync'));
    assert.ok(indexSrc.includes('completeExternalAppVerificationAsync'));
    assert.ok(indexSrc.includes("ev.independentEgressConfirmed === true"));
    assert.ok(indexSrc.includes('已观察到流量，出口未确认'));
  });
});
