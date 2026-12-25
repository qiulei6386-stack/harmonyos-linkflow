// Daily feature 6: one export path for the diagnostics page and the settings page.
// - The report still comes from ConnectionController.exportAnonymousDiagnosticsReport()
//   (Stage2DiagnosticReport -> Sanitizer.redactText in memory, no private report copy).
// - An allowlist rebuilds it from known-safe fields only: no addresses, credentials, device
//   identifiers, personal app lists or visited content. Nothing is uploaded.
// - The user saves the COMPLETE report with the system save dialog; truncation is only for the page.
// - Saved, cancelled, failed and incomplete writes are told apart and explained.
// Synthetic data only; fake writers stand in for the file system.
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
let ExportMod;
let SanitizerMod;
let ProbeModelsMod;
let LocaleMod;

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
      queue.push(`${path.posix.normalize(path.posix.join(path.posix.dirname(rel), spec))}.ets`);
      return `from ${q}${spec}.mjs${q}`;
    });
    const outPath = path.join(outRoot, rel.replace(/\.ets$/, '.mjs'));
    fs.mkdirSync(path.dirname(outPath), { recursive: true });
    fs.writeFileSync(outPath, rewritten, 'utf8');
  }
}

function readEts(rel) {
  return fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
}

const NOW = 1_766_000_000_000;

function kind(n) {
  return {
    created: n, closed: n, active: 0, maxLiveAgeMs: 10, maxIdleAgeMs: 5, idleOver5mActive: 0,
    closedNormal: n, closedNetworkReset: 0, closedOffline: 0, closedTimeout: 0, closedReset: 0, closedCoreStop: 0
  };
}

// Shaped like Stage2DiagnosticReport. Every free-text field carries something that must never leave
// the phone: server and visited addresses, credentials, device details and app names.
function syntheticRawReport() {
  return {
    reportVersion: '1.0.0-client-sanitized',
    generatedAtMs: NOW - 1000,
    stateSnapshot: {
      state: 'CONNECTED',
      generation: 7,
      sessionId: '11111111-1111-4111-8111-111111111111',
      tunFd: 42,
      coreRunning: true,
      dataPlaneVerified: true,
      reason: 'Connected to edge.example.com:443 via 203.0.113.7',
      errorCode: 'ERR_CONFIG_MISSING',
      errorMessage: 'trojan://secretpass@edge.example.com:443 failed',
      updatedAtMs: NOW - 900,
      connectedSinceMs: NOW - 950,
      history: [
        { timestampMs: NOW - 990, generation: 6, fromState: 'DISCONNECTED', toState: 'CONNECTING', reason: 'user tapped edge.example.com', errorCode: '' },
        { timestampMs: NOW - 980, generation: 7, fromState: 'CONNECTING', toState: 'CONNECTED', reason: 'ok 192.168.1.10', errorCode: 'ERR_core.example.com' },
        { timestampMs: NOW - 970, generation: 7, fromState: 'CONNECTED', toState: 'MADE_UP_STATE', reason: 'x', errorCode: 'ERR_DEADBEEFCAFE1234' }
      ]
    },
    layeredEvidence: {
      capturedAtMs: NOW - 800,
      overallState: 'CONNECTED',
      hostApp: { lifecycleState: 'FOREGROUND', lastTransitionMs: NOW - 700, uiVisible: true },
      vpnService: {
        authorizationGranted: true,
        extensionAlive: true,
        phase: 'TUN_PROBE_ACTIVE',
        tunFd: 42,
        previousTunFd: 41,
        routeSummary: 'route 10.0.0.0/8 via 192.168.1.1 dev wlan0',
        ipv6CoverageState: 'disabled_ipv4_only',
        ipv6BoundarySummary: 'fe80::1%wlan0 not tunneled'
      },
      singBoxCore: { loaded: true, running: true, sessionId: 9, lastErrorCode: '', restartReason: 'restart after edge.example.com timeout' },
      tunForwarding: { rxBytes: 1000, txBytes: 2000, rxDeltaBytes: 10, txDeltaBytes: 20, errorCount: 0, dropCount: 1, observationState: 'ACTIVE_FLOWING' },
      endToEnd: {
        status: 'VERIFIED_EXPECTED_CHANNEL',
        latencyMs: 88,
        checkedAtMs: NOW - 600,
        usedDirectFallback: false,
        corroboratedByTunDelta: true,
        independentEgressConfirmed: true,
        boundProfileId: 'profile_secret_id',
        detail: 'visited https://news.example.org/article?id=42'
      },
      healthAssessment: {
        verdict: 'HEALTHY_VERIFIED',
        verificationStage: 'VERIFIED_USABLE',
        isFakeConnectionSuspected: false,
        shouldTriggerBoundedRecovery: false,
        summary: 'egress 198.51.100.4 confirmed'
      }
    },
    trafficRate: {
      rxBytes: 5000, txBytes: 6000, rxDeltaBytes: 50, txDeltaBytes: 60, rxRateBps: 500, txRateBps: 600,
      sampledAtMs: NOW - 500, coreSessionId: 9, counterEpochChanged: false
    },
    notificationStatus: { permissionGranted: true, active: true, lastErrorCode: 0, statusNote: 'published for user@example.com' },
    telemetry: {
      collectedAtMs: NOW - 400,
      sessionStartCount: 3,
      connectedSuccessCount: 3,
      disconnectCount: 2,
      unplannedDisconnectCount: 1,
      reconnectAttemptCount: 4,
      reconnectSuccessCount: 3,
      autoRecoverySuccessCount: 2,
      fakeConnectionDetectedCount: 0,
      manualInterventionCount: 0,
      networkSwitchCount: 5,
      serviceReclaimCount: 1,
      authDeniedCount: 0,
      activeSessionUptimeMs: 1000,
      continuousTunnelUptimeMs: 2000,
      postRecoveryUptimeMs: 500,
      lastMetricsSampledAtMs: NOW - 300,
      cumulativeConnectedDurationMs: 9000,
      longestOutageMs: 300,
      lastEndToEndLatencyMs: 88,
      recoveryDurationsMs: [100, 200],
      lastDisconnectReason: 'network_lost',
      disconnectReasonCounts: ['network_lost:2', 'timeout talking to edge.example.com:1', 'USER_STOP:1'],
      latestPowerSnapshot: {
        sampledAtMs: NOW - 200, batterySOC: 80, batteryTemperatureC: 31, chargingStatus: 1, powerMode: 600,
        powerModeLabel: 'Normal mode on Mate 70 SN12345678', thermalLevel: 1, isScreenActive: true,
        osFullName: 'HarmonyOS 6.0.0.120 (Mate 70 Pro)', sdkApiVersion: 20
      },
      latestCoreMetrics: {
        memoryWarnings: { count: 1, criticalCount: 0, acceptedCount: 0, lastAtMs: NOW - 9000, lastCritical: false,
          lastOutcome: 'in use by com.example.bank', releasesBefore: 0 },
        memoryRelief: { requests: 3, queued: 2, released: 1, powerReleases: 4, lastResult: 'released for com.example.bank', lastAtMs: NOW - 9000,
          lastReleasedAtMs: NOW - 8990, lastTookUs: 4100, node: 'edge.example.com',
          skipped: { busy: 0, noSession: 0, disabled: 0, awake: 0, transfer: 1, recent: 1, nothing: 0, why: 'com.example.bank' },
          before: { anonBytes: 41e6, fileBytes: 58e6, swapBytes: 7e6, returnableBytes: 5e6, path: '/data/storage/secret' },
          after: { anonBytes: 36e6, fileBytes: 58e6, swapBytes: 7e6, returnableBytes: 1e5 } },
        nodeFailover: { node: 'proxy_node_secret_id_1a2b3c4d', from: 'proxy_node_profile_secret_id_5e6f7a8b', reason: 'answer', atMs: NOW - 7000,
          changes: 1, trials: 4, alarms: 2, nobody: 1, backups: 1, server: 'edge.example.com',
          nodes: ['proxy_node_profile_secret_id_5e6f7a8b', 'proxy_node_secret_id_1a2b3c4d'] },
        sessionId: 9, toolchainPatchId: 'tlsdesc_fix', running: true, tunChannelAlive: true, uptimeMs: 1000,
        tunInterface: 'tun0', tunRxBytes: 11, tunTxBytes: 12, tunRxPackets: 13, tunTxPackets: 14, tunRxErrors: 0,
        tunTxErrors: 0, tunRxDrops: 0, tunTxDrops: 0, activeConnections: 3, openFdCount: 37,
        connectionLifecycle: { activeTotal: 3, stream: kind(4), packet: kind(5), flow: kind(6), halfClosedActive: 0, staleReclaimed: 1 },
        fdBreakdown: {
          total: 37, socketTotal: 9, tcpSockets: 5, udpSockets: 2, unixSockets: 1, netlinkSockets: 1, otherSockets: 0,
          pipe: 2, anonInodeEventpoll: 1, anonInodeOther: 0, devNode: 1, regularFile: 20, regularAppSandbox: 10,
          regularSystem: 5, regularProcSys: 3, regularTmpMem: 1, regularOther: 1, other: 4
        },
        startCount: 3, startFailureCount: 0, stopCount: 2, rawNetworkEvents: 9, networkSwitches: 5,
        coreResetCount: 0, routerResetCount: 0, interfaceResetCount: 1, interfaceRefreshCount: 2,
        interfaceEnumCount: 3, interfaceAddrQueryCount: 4, interfaceRefreshSkipped: 1, lastInterfaceCount: 2,
        protectSuccess: 10, protectFailure: 0, offlineDialAborts: 1, heapAllocBytes: 1000, heapSysBytes: 2000,
        processRssBytes: 3000, processMemory: { anonBytes: 1200, fileBytes: 1700, sharedBytes: 100, swapBytes: 50, peakBytes: 4000, goBytes: 900, path: '/data/app/x' },
        oomScoreAdj: 0, heldByClient: true, clientChangedAtMs: NOW - 8000,
        numGoroutine: 20, numGc: 5, numForcedGc: 1, gcPauseTotalNs: 100, gcCpuFraction: 0.01,
        forcedFreeOsCount: 1, freeOsDebouncedCount: 2, effectivePowerMode: 'balanced', baseMemLimitMb: 64,
        memLimitMb: 48, effectiveGoGc: 50, powerScenario: 'screen_on', thermalLevel: 1, lastErrorCode: 'ERR_DIAL_TIMEOUT'
      },
      overheadAttribution: {
        appLayerHeartbeatCount: 0, coreAutoProbeCount: 1, appActiveProbeCount: 2, userBusinessRxBytes: 3,
        userBusinessTxBytes: 4, protocolKeepaliveNote: 'keepalive to edge.example.com',
        ioStats: { snapshotWritesExecuted: 1, snapshotWritesSkipped: 2, logBatchFlushes: 3, logEventsBuffered: 4, logEventsFlushed: 5, incrementalReads: 6, fullReads: 7 }
      },
      lastExitSummary: 'killed while visiting https://video.example.net',
      appKilledRecords: [
        { occurredAtMs: NOW - 5000, receivedAtMs: NOW - 4000, deliveryDelayMs: 1000, isDelayedDelivery: true, reason: 'killed by com.example.cleaner', foreground: false }
      ],
      lastVpnLoss: {
        cause: 'low_memory', systemReason: 'killed by com.example.cleaner', lastAliveAtMs: NOW - 170000, endedAtMs: NOW - 5000,
        noticedAtMs: NOW - 4500, noticeReceivedAtMs: NOW - 4000,
        lastSample: {
          sessionId: 9, tunInterface: 'tun0', processRssBytes: 100343808, heapAllocBytes: 3799320, openFdCount: 53, activeConnections: 6,
          processMemory: { anonBytes: 41000000, fileBytes: 58000000, sharedBytes: 1343808, swapBytes: 7000000, peakBytes: 130450000 },
          forcedFreeOsCount: 2, sampledAtMs: NOW - 164000, lastErrorCode: 'timeout talking to 203.0.113.7',
          oomScoreAdj: 500, heldByClient: 'by com.example.bank', clientChangedAtMs: NOW - 6000,
          keepTraffic: { runs: 14, failures: 1, bytes: 230000, lastAtMs: NOW - 170000, lastCode: 0, resolver: '223.5.5.5' },
          memoryWarnings: { count: 3, criticalCount: 1, acceptedCount: 2, lastAtMs: NOW - 164000, lastCritical: true,
            lastOutcome: 'accepted', releasesBefore: 1, note: 'edge.example.com' },
          memoryRelief: { requests: 3, queued: 2, released: 1, powerReleases: 4, lastResult: 'transfer', lastAtMs: NOW - 9000,
          lastReleasedAtMs: NOW - 8990, lastTookUs: 4100, node: 'edge.example.com',
          skipped: { busy: 0, noSession: 0, disabled: 0, awake: 0, transfer: 1, recent: 1, nothing: 0, why: 'com.example.bank' },
          before: { anonBytes: 41e6, fileBytes: 58e6, swapBytes: 7e6, returnableBytes: 5e6, path: '/data/storage/secret' },
          after: { anonBytes: 36e6, fileBytes: 58e6, swapBytes: 7e6, returnableBytes: 1e5 } }
        }
      },
      batteryUsageSummaries: ['com.tencent.mm 12%', 'com.example.bank 3%'],
      appEventMarkers: [
        'exported_anonymous_diagnostics:/data/storage/el2/base/haps/entry/files/linkflow/stage2_telemetry_sanitized.json',
        'fake_conn@1:edge.example.com'
      ]
    },
    nativeProbe: {
      probedAtMs: NOW - 100,
      coreProbe: {
        ok: true, loaded: true, version: '1.14.9', coreLinked: true, errorCode: '',
        errorMessage: 'loaded from /data/app/el1/bundle/public/com.linkflow/libs/arm64/libsingbox.so'
      },
      physicalNet: { ok: true, netId: 100, bearer: 'WIFI', validated: true, errorCode: 0, message: 'wlan0 192.168.1.10 gw 192.168.1.1 dns 223.5.5.5' }
    },
    vpnProcessLink: { state: 'held by com.example.bank', refusals: 1, losses: 2, lastCode: 16000050, abilityName: 'com.example.bank' },
    backgroundKeepEnabled: true,
    backgroundKeepQuiet: true,
    backgroundKeep: { state: 'held', type: 'transfer to 223.5.5.5', changedAtMs: NOW - 90000, asks: 2, suspensions: 1, removals: 0, cancellations: 1,
      lastCode: 9800005, lastReason: 4, noticeText: 'com.example.bank' },
    keepTraffic: { runs: 3, failures: 1, bytes: 48000, lastAtMs: NOW - 60000, lastCode: -1, resolver: '223.5.5.5', answer: 'edge.example.com' },
    reconnectAfterSystemEnd: { started: 2, connected: 1, lastEndedAtMs: 1766505120000, lastStartedAtMs: 1766530800000,
      lastConnectedAtMs: 1766530801000, lastInBackground: true, lastResult: 'with com.example.bank', scopeFingerprint: 'com.example.bank' },
    lastConfigSummary: '通过 (ArkTS + MTU + libsingbox.so 校验): vless edge.example.com:443 sni=cdn.example.com'
  };
}

// The exact chain the controller uses before the page gets the text.
function controllerSanitizedJson(raw) {
  return SanitizerMod.Sanitizer.redactText(JSON.stringify(raw, null, 2));
}

const PLANTED = [
  'edge.example.com', '203.0.113.7', 'secretpass', '11111111-1111-4111-8111-111111111111', '192.168.1',
  '10.0.0.0', 'wlan0', 'fe80::1', 'profile_secret_id', 'news.example.org', '198.51.100.4', 'user@example.com',
  'com.tencent.mm', 'com.example.bank', 'com.example.cleaner', '/data/', 'SN12345678', 'Mate 70',
  'video.example.net', 'cdn.example.com', '223.5.5.5', 'tun0', 'libsingbox.so', 'timeout talking', 'HarmonyOS 6.0.0.120',
  'DEADBEEFCAFE1234', 'core.example.com', 'proxy_node_', '1a2b3c4d'
];

const KIND_KEYS = [
  'created', 'closed', 'active', 'maxLiveAgeMs', 'maxIdleAgeMs', 'idleOver5mActive', 'closedNormal',
  'closedNetworkReset', 'closedOffline', 'closedTimeout', 'closedReset', 'closedCoreStop'
];

const MEMORY_KEYS = ['anonBytes', 'fileBytes', 'sharedBytes', 'swapBytes', 'peakBytes', 'goBytes'];
const RELIEF_KEYS = ['requests', 'queued', 'released', 'powerReleases', 'skippedBusy', 'skippedNoSession', 'skippedDisabled', 'skippedAwake',
  'skippedTransfer', 'skippedRecent', 'skippedNothing', 'lastResult', 'lastAtMs', 'lastReleasedAtMs', 'lastTookUs',
  ...['before', 'after'].flatMap((at) => [at, ...['anonBytes', 'fileBytes', 'swapBytes', 'returnableBytes'].map((k) => `${at}.${k}`)])];
const FAILOVER_KEYS = ['inUse', 'backups', 'changes', 'trials', 'alarms', 'nobody', 'lastReason', 'lastAtMs'];
const WARNING_KEYS = ['count', 'criticalCount', 'acceptedCount', 'lastAtMs', 'lastCritical', 'lastOutcome', 'releasesBefore'];

// The allowlist, written out field by field. Anything not listed here must never appear in a report.
const EXPECTED_KEY_PATHS = [
  'reportKind', 'schemaVersion', 'generatedAtMs', 'exportedAtMs', 'excludedCategories[]',
  'connection', 'connection.state', 'connection.generation', 'connection.tunFd', 'connection.coreRunning',
  'connection.dataPlaneVerified', 'connection.errorCode', 'connection.updatedAtMs', 'connection.connectedSinceMs',
  'connection.recentTransitions[]', 'connection.recentTransitions[].atMs', 'connection.recentTransitions[].generation',
  'connection.recentTransitions[].from', 'connection.recentTransitions[].to', 'connection.recentTransitions[].errorCode',
  'layers', 'layers.capturedAtMs', 'layers.overallState',
  'layers.hostApp', 'layers.hostApp.state', 'layers.hostApp.uiVisible', 'layers.hostApp.lastTransitionMs',
  'layers.vpnService', 'layers.vpnService.authorization', 'layers.vpnService.extensionAlive', 'layers.vpnService.phase',
  'layers.vpnService.tunFd', 'layers.vpnService.previousTunFd', 'layers.vpnService.ipv6CoverageState',
  'layers.core', 'layers.core.loaded', 'layers.core.running', 'layers.core.sessionId', 'layers.core.lastErrorCode',
  'layers.tunForwarding', 'layers.tunForwarding.rxBytes', 'layers.tunForwarding.txBytes', 'layers.tunForwarding.rxDeltaBytes',
  'layers.tunForwarding.txDeltaBytes', 'layers.tunForwarding.errorCount', 'layers.tunForwarding.dropCount',
  'layers.tunForwarding.observationState',
  'layers.endToEnd', 'layers.endToEnd.status', 'layers.endToEnd.latencyMs', 'layers.endToEnd.checkedAtMs',
  'layers.endToEnd.usedDirectFallback', 'layers.endToEnd.corroboratedByTunDelta', 'layers.endToEnd.independentEgressConfirmed',
  'layers.health', 'layers.health.verdict', 'layers.health.verificationStage', 'layers.health.fakeConnectionSuspected',
  'layers.health.shouldTriggerBoundedRecovery',
  'traffic', 'traffic.rxBytes', 'traffic.txBytes', 'traffic.rxDeltaBytes', 'traffic.txDeltaBytes', 'traffic.rxRateBps',
  'traffic.txRateBps', 'traffic.sampledAtMs', 'traffic.coreSessionId', 'traffic.counterEpochChanged',
  'notification', 'notification.permissionGranted', 'notification.active', 'notification.lastErrorCode',
  'stability', 'stability.collectedAtMs', 'stability.sessionStartCount', 'stability.connectedSuccessCount',
  'stability.disconnectCount', 'stability.unplannedDisconnectCount', 'stability.reconnectAttemptCount',
  'stability.reconnectSuccessCount', 'stability.autoRecoverySuccessCount', 'stability.fakeConnectionDetectedCount',
  'stability.manualInterventionCount', 'stability.networkSwitchCount', 'stability.serviceReclaimCount',
  'stability.authDeniedCount', 'stability.activeSessionUptimeMs', 'stability.continuousTunnelUptimeMs',
  'stability.postRecoveryUptimeMs', 'stability.lastMetricsSampledAtMs', 'stability.cumulativeConnectedDurationMs',
  'stability.longestOutageMs', 'stability.lastEndToEndLatencyMs', 'stability.recoveryDurationsMs[]',
  'stability.lastDisconnectReasonCode', 'stability.disconnectReasons[]', 'stability.disconnectReasons[].code',
  'stability.disconnectReasons[].count', 'stability.otherDisconnectReasonCount', 'stability.appKilledCount',
  'stability.appKilledDelayedCount', 'stability.lastVpnLoss',
  ...['cause', 'systemReason', 'lastAliveAtMs', 'endedAtMs', 'noticedAtMs', 'noticeReceivedAtMs', 'sampledAtMs', 'sampleAgeAtEndMs',
    'processRssBytes', 'processMemory', 'oomScoreAdj', 'heldByClient', 'clientChangedAtMs', 'trafficRuns', 'lastTrafficAtMs', 'heapAllocBytes',
    'openFdCount', 'activeConnections', 'forcedFreeOsCount', 'memoryWarnings', 'memoryRelief',
    ...MEMORY_KEYS.map((k) => `processMemory.${k}`),
    ...WARNING_KEYS.map((k) => `memoryWarnings.${k}`), ...RELIEF_KEYS.map((k) => `memoryRelief.${k}`)].map((k) => `stability.lastVpnLoss.${k}`),
  'coreRuntime.processMemory', ...MEMORY_KEYS.map((k) => `coreRuntime.processMemory.${k}`),
  'coreRuntime.oomScoreAdj', 'coreRuntime.heldByClient', 'coreRuntime.clientChangedAtMs',
  'vpnProcessLink', 'vpnProcessLink.state', 'vpnProcessLink.refusals', 'vpnProcessLink.losses', 'vpnProcessLink.lastCode',
  'backgroundKeep', ...['enabled', 'quiet', 'state', 'type', 'changedAtMs', 'asks', 'suspensions', 'removals', 'cancellations', 'lastCode', 'lastReason',
    'trafficRuns', 'trafficFailures', 'trafficBytes', 'lastTrafficAtMs', 'lastTrafficCode'].map((k) => `backgroundKeep.${k}`),
  'reconnectAfterSystemEnd', 'reconnectAfterSystemEnd.started', 'reconnectAfterSystemEnd.connected', 'reconnectAfterSystemEnd.lastEndedAtMs',
  'reconnectAfterSystemEnd.lastStartedAtMs', 'reconnectAfterSystemEnd.lastConnectedAtMs', 'reconnectAfterSystemEnd.lastInBackground',
  'reconnectAfterSystemEnd.lastResult',
  'coreRuntime.memoryRelief', ...RELIEF_KEYS.map((k) => `coreRuntime.memoryRelief.${k}`),
  'coreRuntime.nodeFailover', ...FAILOVER_KEYS.map((k) => `coreRuntime.nodeFailover.${k}`),
  'coreRuntime.memoryWarnings', ...WARNING_KEYS.map((k) => `coreRuntime.memoryWarnings.${k}`),
  'stability.batteryUsageSummaryCount', 'stability.appEventMarkerCount',
  'stability.overhead', 'stability.overhead.appLayerHeartbeatCount', 'stability.overhead.coreAutoProbeCount',
  'stability.overhead.appActiveProbeCount', 'stability.overhead.userBusinessRxBytes', 'stability.overhead.userBusinessTxBytes',
  'stability.ioStats', 'stability.ioStats.snapshotWritesExecuted', 'stability.ioStats.snapshotWritesSkipped',
  'stability.ioStats.logBatchFlushes', 'stability.ioStats.logEventsBuffered', 'stability.ioStats.logEventsFlushed',
  'stability.ioStats.incrementalReads', 'stability.ioStats.fullReads',
  'power', 'power.sampledAtMs', 'power.batterySOC', 'power.batteryTemperatureC', 'power.chargingStatus', 'power.powerMode',
  'power.thermalLevel', 'power.isScreenActive', 'power.sdkApiVersion',
  'coreRuntime', 'coreRuntime.sessionId', 'coreRuntime.running', 'coreRuntime.tunChannelAlive', 'coreRuntime.uptimeMs',
  'coreRuntime.toolchainPatchId', 'coreRuntime.tunRxBytes', 'coreRuntime.tunTxBytes', 'coreRuntime.tunRxPackets',
  'coreRuntime.tunTxPackets', 'coreRuntime.tunRxErrors', 'coreRuntime.tunTxErrors', 'coreRuntime.tunRxDrops',
  'coreRuntime.tunTxDrops', 'coreRuntime.activeConnections', 'coreRuntime.openFdCount', 'coreRuntime.startCount',
  'coreRuntime.startFailureCount', 'coreRuntime.stopCount', 'coreRuntime.rawNetworkEvents', 'coreRuntime.networkSwitches',
  'coreRuntime.coreResetCount', 'coreRuntime.routerResetCount', 'coreRuntime.interfaceResetCount',
  'coreRuntime.interfaceRefreshCount', 'coreRuntime.interfaceEnumCount', 'coreRuntime.interfaceAddrQueryCount',
  'coreRuntime.interfaceRefreshSkipped', 'coreRuntime.lastInterfaceCount', 'coreRuntime.protectSuccess',
  'coreRuntime.protectFailure', 'coreRuntime.offlineDialAborts', 'coreRuntime.heapAllocBytes', 'coreRuntime.heapSysBytes',
  'coreRuntime.processRssBytes', 'coreRuntime.numGoroutine', 'coreRuntime.numGc', 'coreRuntime.numForcedGc',
  'coreRuntime.gcPauseTotalNs', 'coreRuntime.gcCpuFraction', 'coreRuntime.forcedFreeOsCount',
  'coreRuntime.freeOsDebouncedCount', 'coreRuntime.baseMemLimitMb', 'coreRuntime.memLimitMb', 'coreRuntime.effectiveGoGc',
  'coreRuntime.thermalLevel', 'coreRuntime.effectivePowerMode', 'coreRuntime.powerScenario', 'coreRuntime.lastErrorCode',
  'coreRuntime.fdBreakdown', 'coreRuntime.fdBreakdown.total', 'coreRuntime.fdBreakdown.socketTotal',
  'coreRuntime.fdBreakdown.tcpSockets', 'coreRuntime.fdBreakdown.udpSockets', 'coreRuntime.fdBreakdown.unixSockets',
  'coreRuntime.fdBreakdown.netlinkSockets', 'coreRuntime.fdBreakdown.otherSockets', 'coreRuntime.fdBreakdown.pipe',
  'coreRuntime.fdBreakdown.anonInodeEventpoll', 'coreRuntime.fdBreakdown.anonInodeOther', 'coreRuntime.fdBreakdown.devNode',
  'coreRuntime.fdBreakdown.regularFile', 'coreRuntime.fdBreakdown.regularAppSandbox', 'coreRuntime.fdBreakdown.regularSystem',
  'coreRuntime.fdBreakdown.regularProcSys', 'coreRuntime.fdBreakdown.regularTmpMem', 'coreRuntime.fdBreakdown.regularOther',
  'coreRuntime.fdBreakdown.other',
  'coreRuntime.connections', 'coreRuntime.connections.activeTotal', 'coreRuntime.connections.halfClosedActive',
  'coreRuntime.connections.staleReclaimed',
  ...['stream', 'packet', 'flow'].flatMap((k) => [`coreRuntime.connections.${k}`, ...KIND_KEYS.map((f) => `coreRuntime.connections.${k}.${f}`)]),
  'nativeProbe', 'nativeProbe.probedAtMs', 'nativeProbe.coreOk', 'nativeProbe.coreLoaded', 'nativeProbe.coreLinked',
  'nativeProbe.coreVersion', 'nativeProbe.coreErrorCode', 'nativeProbe.physicalOk', 'nativeProbe.physicalValidated',
  'nativeProbe.physicalBearer', 'nativeProbe.physicalErrorCode',
  'configCheck'
];

function collectKeyPaths(value, prefix, out) {
  if (Array.isArray(value)) {
    out.add(`${prefix}[]`);
    for (const item of value) {
      if (item !== null && typeof item === 'object') {
        collectKeyPaths(item, `${prefix}[]`, out);
      }
    }
    return;
  }
  for (const [key, child] of Object.entries(value)) {
    const p = prefix.length > 0 ? `${prefix}.${key}` : key;
    if (Array.isArray(child)) {
      collectKeyPaths(child, p, out);
    } else {
      out.add(p);
      if (child !== null && typeof child === 'object') {
        collectKeyPaths(child, p, out);
      }
    }
  }
}

function unionValues(src, typeName) {
  const m = src.match(new RegExp(`export type ${typeName} =([\\s\\S]*?);`));
  assert.ok(m, typeName);
  return [...m[1].matchAll(/'([^']+)'/g)].map((x) => x[1]).sort();
}

function sliceBetween(src, startNeedle, endNeedle) {
  const start = src.indexOf(startNeedle);
  assert.ok(start >= 0, startNeedle);
  const end = src.indexOf(endNeedle, start + startNeedle.length);
  assert.ok(end > start, endNeedle);
  return src.slice(start, end);
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-daily-f6-'));
  const done = new Set();
  transpileClosure('core/DiagnosticsReportExport.ets', tmpDir, done);
  transpileClosure('common/Sanitizer.ets', tmpDir, done);
  transpileClosure('common/ProbeModels.ets', tmpDir, done);
  transpileClosure('core/LocaleManager.ets', tmpDir, done);
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  ExportMod = await load('core/DiagnosticsReportExport.mjs');
  SanitizerMod = await load('common/Sanitizer.mjs');
  ProbeModelsMod = await load('common/ProbeModels.mjs');
  LocaleMod = await load('core/LocaleManager.mjs');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Daily feature 6: anonymous diagnostics report', () => {
  it('keeps only allowlisted fields: no address, credential, device identifier, app name or visited content', () => {
    const E = ExportMod.DiagnosticsReportExport;
    const built = E.buildFromSanitizedJson(controllerSanitizedJson(syntheticRawReport()), NOW);
    assert.equal(built.ok, true, built.errorCode);
    assert.equal(built.errorCode, '');
    for (const planted of PLANTED) {
      assert.equal(built.fullJson.includes(planted), false, `leaked: ${planted}`);
      assert.equal(built.previewText.includes(planted), false, `leaked into preview: ${planted}`);
    }
    assert.deepEqual(E.findForbiddenContent(built.fullJson), []);

    const report = JSON.parse(built.fullJson);
    const paths = new Set();
    collectKeyPaths(report, '', paths);
    assert.deepEqual([...paths].sort(), [...new Set(EXPECTED_KEY_PATHS)].sort(), 'field list must equal the allowlist');

    // Useful, harmless values survive.
    assert.equal(report.reportKind, 'linkflow-diagnostics');
    assert.equal(report.exportedAtMs, NOW);
    assert.deepEqual(report.excludedCategories, ['server_addresses', 'credentials', 'device_identifiers', 'app_lists', 'visited_content']);
    assert.equal(report.connection.state, 'CONNECTED');
    assert.equal(report.connection.errorCode, 'ERR_CONFIG_MISSING');
    assert.deepEqual(report.connection.recentTransitions.map((t) => [t.from, t.to, t.errorCode]), [
      ['DISCONNECTED', 'CONNECTING', ''],
      ['CONNECTING', 'CONNECTED', 'OTHER'],
      ['CONNECTED', 'UNKNOWN', 'OTHER']
    ]);
    assert.equal(report.layers.vpnService.authorization, 'granted');
    assert.equal(report.layers.vpnService.ipv6CoverageState, 'disabled_ipv4_only');
    assert.equal(report.layers.endToEnd.status, 'VERIFIED_EXPECTED_CHANNEL');
    assert.equal(report.traffic.rxBytes, 5000);
    assert.deepEqual(report.stability.disconnectReasons, [
      { code: 'network_lost', count: 2 },
      { code: 'USER_STOP', count: 1 }
    ]);
    assert.equal(report.stability.otherDisconnectReasonCount, 1);
    assert.equal(report.stability.lastDisconnectReasonCode, 'network_lost');
    assert.equal(report.stability.appKilledCount, 1);
    assert.equal(report.stability.appKilledDelayedCount, 1);
    assert.deepEqual(report.stability.lastVpnLoss, {
      cause: 'low_memory', systemReason: 'OTHER', lastAliveAtMs: NOW - 170000, endedAtMs: NOW - 5000, noticedAtMs: NOW - 4500,
      noticeReceivedAtMs: NOW - 4000, sampledAtMs: NOW - 164000, sampleAgeAtEndMs: 159000, processRssBytes: 100343808,
      processMemory: { anonBytes: 41000000, fileBytes: 58000000, sharedBytes: 1343808, swapBytes: 7000000, peakBytes: 130450000, goBytes: -1 },
      oomScoreAdj: 500, heldByClient: null, clientChangedAtMs: NOW - 6000, trafficRuns: 14, lastTrafficAtMs: NOW - 170000,
      heapAllocBytes: 3799320, openFdCount: 53, activeConnections: 6, forcedFreeOsCount: 2,
      memoryWarnings: { count: 3, criticalCount: 1, acceptedCount: 2, lastAtMs: NOW - 164000, lastCritical: true, lastOutcome: 'accepted', releasesBefore: 1 },
      memoryRelief: { requests: 3, queued: 2, released: 1, powerReleases: 4, skippedBusy: 0, skippedNoSession: 0, skippedDisabled: 0,
        skippedAwake: 0, skippedTransfer: 1, skippedRecent: 1, skippedNothing: 0, lastResult: 'transfer', lastAtMs: NOW - 9000,
        lastReleasedAtMs: NOW - 8990, lastTookUs: 4100,
        before: { anonBytes: 41e6, fileBytes: 58e6, swapBytes: 7e6, returnableBytes: 5e6 },
        after: { anonBytes: 36e6, fileBytes: 58e6, swapBytes: 7e6, returnableBytes: 1e5 } }
    });
    assert.equal(report.coreRuntime.memoryWarnings.lastOutcome, 'OTHER');
    assert.equal(report.coreRuntime.memoryRelief.lastResult, 'OTHER');
    assert.deepEqual(report.coreRuntime.nodeFailover,
      { inUse: 1, backups: 1, changes: 1, trials: 4, alarms: 2, nobody: 1, lastReason: 'answer', lastAtMs: NOW - 7000 });
    assert.deepEqual(report.coreRuntime.processMemory, { anonBytes: 1200, fileBytes: 1700, sharedBytes: 100, swapBytes: 50, peakBytes: 4000, goBytes: 900 });
    assert.equal(report.coreRuntime.oomScoreAdj, 0, 'the best rank is no missing one');
    assert.equal(report.coreRuntime.heldByClient, true);
    assert.equal(report.coreRuntime.clientChangedAtMs, NOW - 8000);
    assert.deepEqual(report.vpnProcessLink, { state: 'UNKNOWN', refusals: 1, losses: 2, lastCode: 16000050 });
    assert.deepEqual(report.backgroundKeep, { enabled: true, quiet: true, state: 'held', type: 'UNKNOWN', changedAtMs: NOW - 90000, asks: 2,
      suspensions: 1, removals: 0, cancellations: 1, lastCode: 9800005, lastReason: 4, trafficRuns: 3, trafficFailures: 1, trafficBytes: 48000,
      lastTrafficAtMs: NOW - 60000, lastTrafficCode: -1 });
    assert.deepEqual(report.reconnectAfterSystemEnd, { started: 2, connected: 1, lastEndedAtMs: 1766505120000, lastStartedAtMs: 1766530800000,
      lastConnectedAtMs: 1766530801000, lastInBackground: true, lastResult: 'OTHER' });
    assert.equal(report.stability.batteryUsageSummaryCount, 2, 'app battery lines are counted, never copied');
    assert.equal(report.stability.appEventMarkerCount, 2);
    assert.equal(report.power.sdkApiVersion, 20);
    assert.equal(report.coreRuntime.lastErrorCode, 'ERR_DIAL_TIMEOUT');
    assert.equal(report.coreRuntime.openFdCount, 37);
    assert.equal(report.coreRuntime.connections.flow.created, 6);
    assert.equal(report.nativeProbe.coreVersion, '1.14.9');
    assert.equal(report.nativeProbe.physicalBearer, 'WIFI');
    assert.equal(report.configCheck, 'passed');
  });

  it('state names come from the real enums, so a renamed state cannot slip through as free text', () => {
    const diagSrc = readEts('core/ConnectionDiagnostics.ets');
    const probeSrc = readEts('common/ProbeModels.ets');
    const M = ExportMod;
    assert.deepEqual([...M.DIAG_CONNECTION_STATES].sort(), Object.values(ProbeModelsMod.ConnectionState).sort());
    assert.deepEqual([...M.DIAG_PROBE_PHASES].sort(), Object.values(ProbeModelsMod.Stage1ProbePhase).sort());
    assert.deepEqual([...M.DIAG_IPV6_COVERAGE_STATES].sort(), unionValues(probeSrc, 'Ipv6TunnelCoverageState'));
    assert.deepEqual([...M.DIAG_HOST_APP_STATES].sort(), unionValues(diagSrc, 'HostAppLifecycleState'));
    assert.deepEqual([...M.DIAG_TUN_OBSERVATION_STATES].sort(), unionValues(diagSrc, 'TunObservationState'));
    assert.deepEqual([...M.DIAG_E2E_STATUSES].sort(), unionValues(diagSrc, 'EndToEndStatus'));
    assert.deepEqual([...M.DIAG_HEALTH_VERDICTS].sort(), unionValues(diagSrc, 'ConnectionHealthVerdict'));
    assert.deepEqual([...M.DIAG_VERIFICATION_STAGES].sort(), unionValues(diagSrc, 'ConnectionVerificationStage'));
  });

  it('of a change of node only one of the two known reasons is told, and none when there was no change', () => {
    const E = ExportMod.DiagnosticsReportExport;
    const nodes = ['proxy_node_a', 'proxy_node_b'];
    const still = { node: nodes[0], changes: 0, trials: 0, alarms: 0, nobody: 0, backups: 1, nodes };
    assert.equal(E.nodeFailoverOf(still).lastReason, '');
    assert.equal(E.nodeFailoverOf({ ...still, reason: 'connection' }).lastReason, 'connection');
    assert.equal(E.nodeFailoverOf({ ...still, reason: 'node.example.test' }).lastReason, 'UNKNOWN');
    assert.equal(E.nodeFailoverOf(null), null);
  });

  it('codes are kept only when they cannot carry an address, path, token or long number', () => {
    const E = ExportMod.DiagnosticsReportExport;
    // System error codes have up to 8 digits and stay readable.
    for (const ok of ['ERR_CONFIG_MISSING', 'AUTH_DENIED', 'network_lost', 'disabled_ipv4_only', 'WIFI', 'ERR_PICKER_SAVE_13900042']) {
      assert.equal(E.isSafeCode(ok), true, ok);
    }
    // A phone number (11 digits) or IMEI (15 digits) is refused even inside a code.
    for (const bad of [
      'ERR_X_13800138000', 'edge.example.com', 'ERR_core.example.com', '192.168.1.1', 'fe80::1', 'a/b',
      'user@example.com', '11111111-1111-4111-8111-111111111111', 'ERR_DEADBEEFCAFE1234', 'MixedCaseToken9',
      'with space', '', 'x'.repeat(65), '[REDACTED]', '中文原因'
    ]) {
      assert.equal(E.isSafeCode(bad), false, bad);
    }
  });

  it('the last-line check spots addresses and identifiers in values but ignores field names', () => {
    const E = ExportMod.DiagnosticsReportExport;
    const cases = [
      ['{"a": "203.0.113.7"}', 'ipv4'],
      ['{"a": "fe80::1"}', 'ipv6_or_mac'],
      ['{"a": "aa:bb:cc:dd:ee:ff"}', 'ipv6_or_mac'],
      ['{"a": "https://x"}', 'url'],
      ['{"a": "user@example.com"}', 'email'],
      ['{"a": "com.tencent.mm"}', 'domain_or_bundle'],
      ['{"a": "11111111-1111-4111-8111-111111111111"}', 'uuid'],
      ['{"a": "/data/storage"}', 'path'],
      ['{"a": "x 13800138000"}', 'long_digits'],
      ['{"a": "abcdef0123456789abcd"}', 'long_hex']
    ];
    for (const [json, reason] of cases) {
      assert.ok(E.findForbiddenContent(json).includes(reason), `${json} -> ${reason}`);
    }
    assert.deepEqual(E.findForbiddenContent('{"endToEndIndependentEgressConfirmed": true, "v": "1.14.9", "n": 1234567890123}'), []);
  });

  it('fails closed on empty, damaged or blocked input and never falls back to the raw text', () => {
    const E = ExportMod.DiagnosticsReportExport;
    const empty = E.buildFromSanitizedJson('   ', NOW);
    assert.equal(empty.ok, false);
    assert.equal(empty.errorCode, 'ERR_DIAG_EMPTY');
    assert.equal(empty.fullJson, '');
    const damaged = E.buildFromSanitizedJson('{"stateSnapshot": {"state": "CONNECTED"', NOW);
    assert.equal(damaged.ok, false);
    assert.equal(damaged.errorCode, 'ERR_DIAG_PARSE');
    assert.equal(damaged.fullJson, '');
    assert.equal(damaged.previewText, '');
    const notObject = E.buildFromSanitizedJson('"edge.example.com"', NOW);
    assert.equal(notObject.ok, false);
    assert.equal(notObject.errorCode, 'ERR_DIAG_PARSE');

    // A core from before does not know its rank. That must not read as the best one.
    const older = syntheticRawReport();
    for (const sample of [older.telemetry.latestCoreMetrics, older.telemetry.lastVpnLoss.lastSample]) {
      delete sample.oomScoreAdj;
      delete sample.heldByClient;
      delete sample.clientChangedAtMs;
      delete sample.keepTraffic;
    }
    delete older.keepTraffic;
    const built = E.buildFromSanitizedJson(controllerSanitizedJson(older), NOW);
    assert.equal(built.ok, true, built.errorCode);
    const old = JSON.parse(built.fullJson);
    for (const sample of [old.coreRuntime, old.stability.lastVpnLoss]) {
      assert.deepEqual([sample.oomScoreAdj, sample.heldByClient, sample.clientChangedAtMs], [-1, null, 0]);
    }
    assert.deepEqual([old.stability.lastVpnLoss.trafficRuns, old.stability.lastVpnLoss.lastTrafficAtMs], [0, 0]);
    assert.deepEqual([old.backgroundKeep.trafficRuns, old.backgroundKeep.lastTrafficAtMs, old.backgroundKeep.quiet], [0, 0, true]);

    // A report with sections missing still builds, with safe defaults and empty sections.
    const minimal = E.buildFromSanitizedJson('{"generatedAtMs": 5}', NOW);
    assert.equal(minimal.ok, true);
    const rep = JSON.parse(minimal.fullJson);
    assert.equal(rep.connection.state, 'UNKNOWN');
    assert.equal(rep.power, null);
    assert.equal(rep.coreRuntime, null);
    assert.equal(rep.nativeProbe, null);
    assert.equal(rep.vpnProcessLink, null);
    assert.equal(rep.backgroundKeep, null);
    assert.equal(rep.reconnectAfterSystemEnd, null);
    assert.equal(rep.stability.ioStats, null);
    assert.equal(rep.configCheck, 'not_run');
  });

  it('truncates only the page preview; the saved text is the complete report', () => {
    const E = ExportMod.DiagnosticsReportExport;
    const raw = syntheticRawReport();
    raw.telemetry.recoveryDurationsMs = Array.from({ length: 60 }, (_v, i) => i * 10);
    raw.stateSnapshot.history = Array.from({ length: 50 }, (_v, i) => ({
      timestampMs: NOW - 5000 + i, generation: i, fromState: 'CONNECTING', toState: 'CONNECTED', reason: 'r', errorCode: ''
    }));
    const built = E.buildFromSanitizedJson(controllerSanitizedJson(raw), NOW);
    assert.equal(built.ok, true);
    assert.ok(built.fullJson.length > ExportMod.DIAGNOSTICS_PREVIEW_MAX_CHARS, 'synthetic report is longer than the preview');
    assert.equal(built.previewTruncated, true);
    assert.equal(built.previewText.length, ExportMod.DIAGNOSTICS_PREVIEW_MAX_CHARS);
    assert.ok(built.fullJson.startsWith(built.previewText));
    const rep = JSON.parse(built.fullJson);
    assert.equal(rep.configCheck, 'passed', 'the last field is present: nothing was cut from the file');
    assert.equal(rep.connection.recentTransitions.length, 20, 'bounded list, newest kept');
    assert.equal(rep.connection.recentTransitions[19].generation, 49);
    assert.equal(rep.stability.recoveryDurationsMs.length, 40);
    assert.equal(built.byteLength, new TextEncoder().encode(built.fullJson).byteLength);

    const small = E.buildFromSanitizedJson('{"generatedAtMs": 5}', NOW);
    assert.equal(small.previewTruncated, small.fullJson.length > ExportMod.DIAGNOSTICS_PREVIEW_MAX_CHARS);
  });

  it('tells saved, cancelled, failed and incomplete writes apart', () => {
    const E = ExportMod.DiagnosticsReportExport;
    const bytes = new TextEncoder().encode('{"k": "' + 'v'.repeat(40000) + '"}');
    const total = bytes.byteLength;

    const sink = [];
    const saved = E.writeReportBytes('r.json', bytes, (buf) => { sink.push(buf.byteLength); return buf.byteLength; }, () => total);
    assert.equal(saved.status, 'saved');
    assert.equal(saved.errorCode, '');
    assert.equal(saved.bytesWritten, total);
    assert.equal(saved.bytesExpected, total);

    // Short writes that keep making progress still finish the whole file.
    const trickle = E.writeReportBytes('r.json', bytes, (buf) => Math.min(700, buf.byteLength), () => total);
    assert.equal(trickle.status, 'saved');

    let calls = 0;
    const stalled = E.writeReportBytes('r.json', bytes, (buf) => (++calls <= 2 ? buf.byteLength : 0), () => -1);
    assert.equal(stalled.status, 'incomplete');
    assert.equal(stalled.errorCode, 'ERR_DIAG_SHORT_WRITE');
    assert.ok(stalled.bytesWritten > 0 && stalled.bytesWritten < total);

    let n = 0;
    const brokeMidway = E.writeReportBytes('r.json', bytes, (buf) => { if (++n > 1) { throw new Error('io'); } return buf.byteLength; }, () => -1);
    assert.equal(brokeMidway.status, 'incomplete');

    const brokeAtOnce = E.writeReportBytes('r.json', bytes, () => { throw new Error('io'); }, () => -1);
    assert.equal(brokeAtOnce.status, 'failed');
    assert.equal(brokeAtOnce.errorCode, 'ERR_DIAG_WRITE');
    assert.equal(brokeAtOnce.bytesWritten, 0);

    const shrunk = E.writeReportBytes('r.json', bytes, (buf) => buf.byteLength, () => total - 10);
    assert.equal(shrunk.status, 'incomplete', 'the file on disk is shorter than what was written');
    assert.equal(shrunk.errorCode, 'ERR_DIAG_SIZE_MISMATCH');

    const unknownSize = E.writeReportBytes('r.json', bytes, (buf) => buf.byteLength, () => { throw new Error('stat'); });
    assert.equal(unknownSize.status, 'saved', 'a size check that cannot run does not invent a failure');

    assert.equal(E.checkPayloadBeforeSave('r.json', 0).errorCode, 'ERR_DIAG_EMPTY');
    assert.equal(E.checkPayloadBeforeSave('r.json', ExportMod.DIAGNOSTICS_REPORT_MAX_BYTES + 1).errorCode, 'ERR_DIAG_TOO_LARGE');
    assert.equal(E.checkPayloadBeforeSave('r.json', 10), null);
    assert.equal(E.cancelledSave('r.json', 10).status, 'cancelled');
    assert.equal(E.failedSave('r.json', 10, 'ERR_DIAG_PICKER').status, 'failed');
  });

  it('explains every outcome in plain words in all three locales', () => {
    const E = ExportMod.DiagnosticsReportExport;
    for (const pref of ['zh-Hans', 'zh-Hant', 'en']) {
      const b = LocaleMod.LocaleManager.getBundle(pref);
      const texts = [
        E.describeSaveResult({ status: 'saved', errorCode: '', displayFileName: 'LinkFlow-Diagnostics.json', bytesExpected: 2048, bytesWritten: 2048 }, b),
        E.describeSaveResult(E.cancelledSave('x.json', 10), b),
        E.describeSaveResult(E.failedSave('x.json', 10, 'ERR_DIAG_PICKER'), b),
        E.describeSaveResult(E.failedSave('x.json', 10, 'ERR_DIAG_WRITE'), b),
        E.describeSaveResult({ status: 'incomplete', errorCode: 'ERR_DIAG_SHORT_WRITE', displayFileName: 'x.json', bytesExpected: 900, bytesWritten: 300 }, b),
        E.describeSaveResult(E.failedSave('x.json', 10, 'ERR_DIAG_TOO_LARGE'), b),
        E.describeBuildError('ERR_DIAG_PARSE', b),
        E.describeBuildError('ERR_DIAG_FORBIDDEN_CONTENT', b)
      ];
      for (const t of texts) {
        assert.ok(typeof t === 'string' && t.length > 0, pref);
        assert.equal(/\{[a-z]+\}/.test(t), false, `unfilled placeholder: ${t}`);
      }
      assert.equal(new Set(texts).size, texts.length, `${pref}: every outcome has its own message`);
      assert.ok(texts[0].includes('LinkFlow-Diagnostics.json'));
      assert.ok(texts[4].includes('300') && texts[4].includes('900'));
      for (const key of ['diagSaving', 'diagPreviewTruncatedNote', 'diagPrivacyFooter', 'diagExportedReady']) {
        assert.ok(typeof b[key] === 'string' && b[key].length > 0, `${pref}.${key}`);
      }
      assert.equal(/\{[a-z]+\}/.test(LocaleMod.LocaleManager.fillCount(b.diagPreviewTruncatedNote, 1400)), false);
    }
  });

  it('the diagnostics page and the settings page use one export path that saves the full report', () => {
    const index = readEts('pages/Index.ets');
    assert.equal(index.includes("exp.path ?? '导出失败：沙箱文件写入不可用'"), false, 'the sandbox path is no longer shown as a result');
    assert.equal((index.match(/exportAnonymousDiagnosticsReport\(\)/g) || []).length, 1, 'one place builds the report');
    const diagBlock = sliceBetween(index, 'onExportAnonymous: () => {', '}\n          })');
    assert.ok(diagBlock.includes('this.exportDiagnosticsReport()'), 'diagnostics page');
    const settingsBlock = sliceBetween(index, 'onExportAndPreviewDiagnostics: () => {', 'onClearTrafficHistory');
    assert.ok(settingsBlock.includes('this.exportDiagnosticsReport()'), 'settings page');
    assert.equal(settingsBlock.includes('exportAnonymousDiagnosticsReport'), false);
    const shared = sliceBetween(index, 'private async exportDiagnosticsReport(): Promise<void> {', '\n  }\n');
    assert.ok(shared.includes('this.controller.exportAnonymousDiagnosticsReport()'));
    assert.ok(shared.includes('DiagnosticsReportExport.buildFromSanitizedJson('));
    assert.ok(shared.includes('DiagnosticsReportFileService.saveReportFile('));
    assert.ok(shared.includes('built.fullJson'), 'the file gets the complete report');
    assert.ok(shared.includes("this.diagExportStatus === 'saving'"), 'a second tap while saving does nothing');

    const view = readEts('ui/DiagnosticsLogView.ets');
    assert.equal(view.includes('if (this.exportedPath.length > 0)'), false, 'a non-empty text no longer means "ready"');
    assert.equal(view.includes('.substring(0, 1400)'), false, 'the preview is cut by the report builder, not the view');
    assert.ok(/this\.exportStatus === 'saved'[\s\S]{0,200}this\.t\(\)\.diagExportedReady/.test(view), 'ready only after a real save');
    assert.ok(view.includes('this.t().diagPreviewTruncatedNote'));
    assert.ok(view.includes(".enabled(this.exportStatus !== 'saving')"));
    assert.ok(view.includes('.accessibilityText(this.exportMessage)'));

    const service = readEts('services/DiagnosticsReportFileService.ets');
    assert.ok(service.includes('new picker.DocumentViewPicker(context)'));
    assert.ok(service.includes('.save(saveOptions)'));
    assert.ok(service.includes("saveOptions.fileSuffixChoices = ['.json']"));
    assert.ok(service.includes('DiagnosticsReportExport.writeReportBytes('));
    assert.ok(service.includes('fileIo.fsyncSync(fd)'));
    assert.ok(/finally\s*\{[\s\S]*fileIo\.closeSync\(file\.fd\)/.test(service), 'the file is always closed');
    for (const src of [service, readEts('core/DiagnosticsReportExport.ets')]) {
      assert.equal(/@kit\.NetworkKit|createHttp|requestPermissionsFromUser|socket\./.test(src), false, 'no upload, no extra permission');
    }
  });
});
