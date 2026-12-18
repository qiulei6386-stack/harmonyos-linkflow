import { after, before, describe, it } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '../..');
const ETS_ROOT = path.join(REPO_ROOT, 'app/entry/src/main/ets');

let tmpDir = '';
let ProbeModels;
let ConnectionStateMachineMod;
let ProfileConfigManagerMod;
let ReconnectPolicyMod;
let TelemetryMetricsMod;
let TrafficRateTrackerMod;
let ConnectionDiagnosticsMod;
let NotificationCardFormatterMod;
let NetworkEventCoalescerMod;
let RetrySchedulerMod;
let GradedRecoveryExecutorMod;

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

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-stage2-test-'));
  const modelsPath = transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  transpileRelFile('common/VpnConfigRules.ets', tmpDir);

  const smPath = transpileRelFile('core/ConnectionStateMachine.ets', tmpDir);
  const cfgPath = transpileRelFile('core/ProfileConfigManager.ets', tmpDir);
  const recPath = transpileRelFile('core/ReconnectPolicy.ets', tmpDir);
  const telPath = transpileRelFile('core/TelemetryMetrics.ets', tmpDir);
  const ratePath = transpileRelFile('core/TrafficRateTracker.ets', tmpDir);
  const diagPath = transpileRelFile('core/ConnectionDiagnostics.ets', tmpDir);
  const notifPath = transpileRelFile('core/NotificationCardFormatter.ets', tmpDir);
  const coalescerPath = transpileRelFile('core/NetworkEventCoalescer.ets', tmpDir);
  const retryPath = transpileRelFile('core/RetryScheduler.ets', tmpDir);
  const gradedPath = transpileRelFile('core/GradedRecoveryExecutor.ets', tmpDir);

  ProbeModels = await import(pathToFileURL(modelsPath).href);
  ConnectionStateMachineMod = await import(pathToFileURL(smPath).href);
  ProfileConfigManagerMod = await import(pathToFileURL(cfgPath).href);
  ReconnectPolicyMod = await import(pathToFileURL(recPath).href);
  TelemetryMetricsMod = await import(pathToFileURL(telPath).href);
  TrafficRateTrackerMod = await import(pathToFileURL(ratePath).href);
  ConnectionDiagnosticsMod = await import(pathToFileURL(diagPath).href);
  NotificationCardFormatterMod = await import(pathToFileURL(notifPath).href);
  NetworkEventCoalescerMod = await import(pathToFileURL(coalescerPath).href);
  RetrySchedulerMod = await import(pathToFileURL(retryPath).href);
  GradedRecoveryExecutorMod = await import(pathToFileURL(gradedPath).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('ConnectionStateMachine.ets (7-State Strict Lifecycle)', () => {
  it('enforces all 7 states, refuses fake CONNECTED without tunFd/coreRunning/verified, and blocks stale generations', () => {
    const { ConnectionState } = ProbeModels;
    const { ConnectionStateMachine } = ConnectionStateMachineMod;

    const sm = new ConnectionStateMachine();
    assert.equal(sm.getState(), ConnectionState.DISCONNECTED);

    const g1 = sm.beginConnecting('sess_1', 'user connect', 1000);
    assert.equal(sm.getState(), ConnectionState.CONNECTING);
    const fakeAttempt = sm.confirmConnected(g1, -1, false, false, 'fake', 1010);
    assert.equal(fakeAttempt, false);
    assert.equal(sm.getState(), ConnectionState.FAILED);
    assert.equal(sm.getSnapshot().errorCode, 'ERR_CORE_READINESS_UNVERIFIED');

    const g2 = sm.beginConnecting('sess_2', 'retry with tun only', 2000);
    assert.equal(sm.attachTunDescriptor(g2, 32, 2010), true);
    const unverifiedCore = sm.confirmConnected(g2, 32, false, false, 'missing core', 2020);
    assert.equal(unverifiedCore, false);
    assert.equal(sm.getState(), ConnectionState.FAILED);

    const g3 = sm.beginConnecting('sess_3', 'real sing-box session', 3000);
    assert.equal(sm.confirmConnected(g3, 49, true, true, 'sing-box ready', 3050), true);
    assert.equal(sm.getState(), ConnectionState.CONNECTED);
    assert.equal(sm.getSnapshot().tunFd, 49);
    assert.equal(sm.getSnapshot().dataPlaneVerified, true);

    assert.equal(sm.enterFailed(g2, 'OLD_ERR', 'stale callback', 3100), false);
    assert.equal(sm.getState(), ConnectionState.CONNECTED);

    assert.equal(sm.enterRetrying(g3, 'network switched', 'NET_LOSS', 'Bearer secretTokenXYZ lost', 3200), true);
    assert.equal(sm.getState(), ConnectionState.RETRYING);
    assert.ok(!sm.getSnapshot().errorMessage.includes('secretTokenXYZ'));

    const g4 = sm.beginConnecting('sess_4', 'reconnect attempt', 4000);
    assert.equal(sm.enterActionRequired(g4, 'AUTH_DENIED', 'user refused VPN', 4050), true);
    assert.equal(sm.getState(), ConnectionState.ACTION_REQUIRED);

    const g5 = sm.beginConnecting('sess_5', 'after consent', 5000);
    assert.equal(sm.confirmConnected(g5, 51, true, true, 'connected', 5050), true);
    assert.equal(sm.beginDisconnecting(g5, 'user stop', 6000), true);
    assert.equal(sm.getState(), ConnectionState.DISCONNECTING);
    assert.equal(sm.completeDisconnected(g5, 'clean stop', 6050), true);
    assert.equal(sm.getState(), ConnectionState.DISCONNECTED);
    assert.equal(sm.getSnapshot().tunFd, -1);
  });
});

describe('ProfileConfigManager.ets (sing-box Config & Anti-Loopback)', () => {
  it('keeps default template empty (zero preset credentials) and validates authorized profile + DNS/TUN invariants', () => {
    const { ProfileConfigManager } = ProfileConfigManagerMod;

    const empty = ProfileConfigManager.createEmptyTemplateProfile();
    assert.equal(ProfileConfigManager.isProfileConfigured(empty), false);
    const emptyBuild = ProfileConfigManager.buildSingBoxConfig(
      empty,
      ProfileConfigManager.createDefaultDnsPolicy(),
      ProfileConfigManager.createDefaultTunRuntimeConfig()
    );
    assert.equal(emptyBuild.valid, false);
    assert.ok(emptyBuild.validation.errors.length >= 2);

    const dryRun = ProfileConfigManager.buildDryRunTunDiagnosticConfig(
      ProfileConfigManager.createDefaultDnsPolicy(),
      ProfileConfigManager.createDefaultTunRuntimeConfig()
    );
    assert.equal(dryRun.valid, true);
    assert.equal(dryRun.isDryRunOnly, true);
    const dryJson = JSON.parse(dryRun.configJson);
    assert.equal(dryJson.inbounds[0].auto_route, false);
    assert.equal(dryJson.certificate.store, 'mozilla');
    assert.equal(dryJson.route.rules[0].action, 'hijack-dns');

    const authProfile = {
      profileId: 'p_test',
      label: 'Test',
      protocol: 'trojan',
      server: 'edge.example.invalid',
      serverPort: 443,
      credential: 'placeholder-test-credential-value',
      tlsEnabled: true,
      serverName: 'edge.example.invalid',
      cipherMethod: 'aes-128-gcm',
      alterId: 0
    };
    assert.equal(ProfileConfigManager.isProfileConfigured(authProfile), true);
    const built = ProfileConfigManager.buildSingBoxConfig(
      authProfile,
      ProfileConfigManager.createDefaultDnsPolicy(),
      ProfileConfigManager.createDefaultTunRuntimeConfig()
    );
    assert.equal(built.valid, true);
    assert.equal(built.isDryRunOnly, false);
    assert.ok(!built.sanitizedSummary.includes('placeholder-test-credential-value'));

    const obj = JSON.parse(built.configJson);
    assert.equal(obj.inbounds[0].type, 'tun');
    assert.equal(obj.inbounds[0].auto_route, false);
    assert.equal(obj.route.auto_detect_interface, false);
    assert.equal(obj.route.default_domain_resolver, 'dns-bootstrap');
    assert.equal(obj.certificate.store, 'mozilla');
    assert.equal(obj.dns.servers[0].detour, 'direct');
  });

  it('rejects unsafe auto_route=true and missing hijack-dns rules', () => {
    const { ProfileConfigManager } = ProfileConfigManagerMod;
    const unsafeJson = JSON.stringify({
      dns: { servers: [{ tag: 'd', type: 'udp', server: '8.8.8.8', detour: 'direct' }] },
      inbounds: [{ type: 'tun', tag: 'tun-in', address: ['10.88.0.2/24'], mtu: 1400, auto_route: true, stack: 'gvisor' }],
      outbounds: [{ type: 'direct', tag: 'direct' }],
      route: { auto_detect_interface: false, default_domain_resolver: 'd', final: 'direct', rules: [] }
    });
    const res = ProfileConfigManager.validateConfigJson(unsafeJson);
    assert.equal(res.valid, false);
    assert.ok(res.errors.some((e) => e.includes('auto_route')));
    assert.ok(res.errors.some((e) => e.includes('hijack-dns')));
  });

  it('enforces VpnConfig <-> sing-box TUN MTU alignment (ClashBox #158 regression)', () => {
    const { ProfileConfigManager } = ProfileConfigManagerMod;
    const dry = ProfileConfigManager.buildDryRunTunDiagnosticConfig(
      ProfileConfigManager.createDefaultDnsPolicy(),
      ProfileConfigManager.createDefaultTunRuntimeConfig()
    );
    assert.equal(ProfileConfigManager.validateMtuAlignment(1400, dry.configJson).valid, true);
    const mismatch = ProfileConfigManager.validateMtuAlignment(1280, dry.configJson);
    assert.equal(mismatch.valid, false);
    assert.ok(mismatch.errors.some((e) => e.includes('MTU mismatch')));
  });
});

describe('ReconnectPolicy.ets (Network Switch, Offline Pause & Low-Power)', () => {
  it('suspends retries offline with zero wakeups, resumes once online, and handles screen-off tuning', () => {
    const { ReconnectPolicy } = ReconnectPolicyMod;

    const p = new ReconnectPolicy(3, 1000, 3000);
    assert.equal(p.onUserStartRequested().action, 'START_CONNECT');
    p.onConnectedSucceeded();

    const sw = p.onNetworkSwitched('CELLULAR', 102);
    assert.equal(sw.action, 'NOTIFY_CORE_NET_CHANGE');

    const lost = p.onNetworkLost(102);
    assert.equal(lost.action, 'PAUSE_OFFLINE');
    assert.equal(p.isWaitingForNetwork(), true);

    const offErr = p.onCoreError('SOCKET_RESET', true);
    assert.equal(offErr.action, 'PAUSE_OFFLINE');

    const avail = p.onNetworkAvailable('WIFI', 103);
    assert.equal(avail.action, 'START_CONNECT');
    const unlinked = p.onCoreError('CORE_LIBRARY_UNAVAILABLE', true);
    assert.equal(unlinked.action, 'FAIL_EXHAUSTED');

    const p2 = new ReconnectPolicy(3, 1500, 5000);
    p2.onUserStartRequested();
    assert.equal(p2.onCoreError('TRANSIENT', true).delayMs, 1500);
    assert.equal(p2.onCoreError('TRANSIENT', true).delayMs, 3000);
    assert.equal(p2.onCoreError('TRANSIENT', true).delayMs, 5000);
    assert.equal(p2.onCoreError('TRANSIENT', true).action, 'FAIL_EXHAUSTED');

    const bgScreenOn = ReconnectPolicy.recommendedPowerTuning(false, true, 600);
    assert.equal(bgScreenOn.powerMode, 'normal');
    assert.equal(bgScreenOn.memLimitMb, 40);
    assert.equal(bgScreenOn.uiPollingEnabled, false);

    const screenOff = ReconnectPolicy.recommendedPowerTuning(false, false, 600);
    assert.equal(screenOff.powerMode, 'screen_off');
    assert.equal(screenOff.memLimitMb, 28);
    assert.equal(screenOff.uiPollingEnabled, false);

    const powerSaveHidden = ReconnectPolicy.recommendedPowerTuning(false, true, 601);
    assert.equal(powerSaveHidden.powerMode, 'power_save');
    assert.equal(powerSaveHidden.memLimitMb, 32);
    assert.equal(powerSaveHidden.uiPollingEnabled, false);

    const fgNormal = ReconnectPolicy.recommendedPowerTuning(true, true, 600);
    assert.equal(fgNormal.powerMode, 'normal');
    assert.equal(fgNormal.memLimitMb, 40);
    assert.equal(fgNormal.uiPollingEnabled, true);
  });
});

describe('TelemetryMetrics.ets (Stage 3/6 Measurement Hooks)', () => {
  it('tracks session uptime, disconnect reasons (redacted), network switches, and OS service reclaims', () => {
    const { TelemetryMetrics } = TelemetryMetricsMod;

    const m = new TelemetryMetrics();
    m.recordSessionAttempt();
    m.recordConnected(1000, false);
    m.recordNetworkSwitch();
    m.recordDisconnect('Bearer secretTokenAbc dropped', 6000);
    m.recordServiceReclaim(7000);
    m.recordReconnectAttempt();
    m.recordConnected(8000, true);

    const snap = m.getSnapshot(11000);
    assert.equal(snap.sessionStartCount, 1);
    assert.equal(snap.connectedSuccessCount, 2);
    assert.equal(snap.reconnectSuccessCount, 1);
    assert.equal(snap.disconnectCount, 1);
    assert.equal(snap.networkSwitchCount, 1);
    assert.equal(snap.serviceReclaimCount, 1);
    assert.equal(snap.activeSessionUptimeMs, 3000);
    assert.equal(snap.cumulativeConnectedDurationMs, 8000);
    assert.ok(!snap.lastDisconnectReason.includes('secretTokenAbc'));
  });
});

describe('TrafficRateTracker.ets (Real TUN Byte Delta & Live Rates)', () => {
  it('computes real byte deltas and rates, handles session counter resets, and avoids division by zero', () => {
    const { TrafficRateTracker } = TrafficRateTrackerMod;
    const tracker = new TrafficRateTracker();

    const s1 = tracker.update(1024, 512, 10000);
    assert.equal(s1.rxBytes, 1024);
    assert.equal(s1.rxRateBps, 0);

    // +10240 rxBytes and +2048 txBytes over 2000ms => 5120 B/s down, 1024 B/s up
    const s2 = tracker.update(11264, 2560, 12000);
    assert.equal(s2.rxDeltaBytes, 10240);
    assert.equal(s2.txDeltaBytes, 2048);
    assert.equal(s2.rxRateBps, 5120);
    assert.equal(s2.txRateBps, 1024);

    // Zero elapsed ms guard
    const sameTs = tracker.update(11264, 2560, 12000);
    assert.equal(sameTs.rxRateBps, 0);
    assert.equal(sameTs.txRateBps, 0);

    // New TUN session counter restart (lower absolute count)
    const restart = tracker.update(2048, 1024, 14000);
    assert.equal(restart.rxDeltaBytes, 2048);
    assert.equal(restart.txDeltaBytes, 1024);
    assert.equal(restart.rxRateBps, 1024);

    tracker.reset();
    assert.equal(tracker.getLatest().rxBytes, 0);
  });
});

describe('ConnectionDiagnostics.ets (5-Layer Evidence, Anti-Fake-Connection & Bounded Probe Gate)', () => {
  it('keeps idle zero traffic delta as IDLE_UNKNOWN, prevents fake HEALTHY_VERIFIED, rate-limits with backoff, and avoids direct fallback', () => {
    const { ConnectionState } = ProbeModels;
    const { ConnectionDiagnostics, RateLimitedProbeGate } = ConnectionDiagnosticsMod;

    const idleTun = ConnectionDiagnostics.assessTunForwarding(1024, 512, 1024, 512, 0, false);
    assert.equal(idleTun.observationState, 'IDLE_UNKNOWN');

    const activeTun = ConnectionDiagnostics.assessTunForwarding(4096, 1024, 1024, 512, 0, true);
    assert.equal(activeTun.observationState, 'ACTIVE_FLOWING');
    assert.equal(activeTun.rxDeltaBytes, 3072);

    const degradedTun = ConnectionDiagnostics.assessTunForwarding(1024, 2048, 1024, 512, 0, true, 2);
    assert.equal(degradedTun.observationState, 'DEGRADED');
    assert.equal(degradedTun.dropCount, 2);

    // Anti-fake-connection: VPN + core + TUN up WITHOUT E2E verification -> TUN_ACTIVE_E2E_UNVERIFIED (never blindly HEALTHY)
    const unverifiedHealth = ConnectionDiagnostics.evaluateHealth(
      ConnectionState.CONNECTED,
      true,
      32,
      true,
      true,
      idleTun,
      { status: 'UNTESTED', latencyMs: 0, checkedAtMs: 0, usedDirectFallback: false, detail: '' },
      200000
    );
    assert.equal(unverifiedHealth.verdict, 'TUN_ACTIVE_E2E_UNVERIFIED');
    assert.equal(unverifiedHealth.isFakeConnectionSuspected, false);

    // Idle >60s after E2E verification -> IDLE_UNKNOWN (never misclassified as disconnect)
    const idleHealth = ConnectionDiagnostics.evaluateHealth(
      ConnectionState.CONNECTED,
      true,
      32,
      true,
      true,
      idleTun,
      { status: 'VERIFIED_EXPECTED_CHANNEL', latencyMs: 45, checkedAtMs: 100000, usedDirectFallback: false, detail: 'ok' },
      200000
    );
    assert.equal(idleHealth.verdict, 'IDLE_UNKNOWN');
    assert.equal(idleHealth.shouldTriggerBoundedRecovery, false);

    // Active requests TX without RX (DEGRADED) OR E2E TUNNEL_FAILURE while physical net online -> SUSPECTED_FAKE_CONNECTION
    const fakeHealth = ConnectionDiagnostics.evaluateHealth(
      ConnectionState.CONNECTED,
      true,
      32,
      true,
      true,
      degradedTun,
      { status: 'TUNNEL_FAILURE', latencyMs: 5000, checkedAtMs: 200000, usedDirectFallback: false, detail: 'timeout' },
      201000
    );
    assert.equal(fakeHealth.verdict, 'SUSPECTED_FAKE_CONNECTION');
    assert.equal(fakeHealth.isFakeConnectionSuspected, true);
    assert.equal(fakeHealth.shouldTriggerBoundedRecovery, true);

    // Target 503 HTTP error -> TARGET_OR_UPSTREAM_ISSUE (does not blame tunnel)
    const targetIssue = ConnectionDiagnostics.evaluateHealth(
      ConnectionState.CONNECTED,
      true,
      32,
      true,
      true,
      activeTun,
      { status: 'TARGET_ERROR', latencyMs: 120, checkedAtMs: 200000, usedDirectFallback: false, detail: 'HTTP 503' },
      200500
    );
    assert.equal(targetIssue.verdict, 'TARGET_OR_UPSTREAM_ISSUE');
    assert.equal(targetIssue.isFakeConnectionSuspected, false);

    // Exponential backoff probe gate
    const gate = new RateLimitedProbeGate(30000, 300000);
    assert.equal(gate.canRunProbe(100000, false, true, false).allowed, false); // screen off blocked
    assert.equal(gate.canRunProbe(100000, true, false, false).allowed, false); // offline blocked
    assert.equal(gate.canRunProbe(100000, true, true, false).allowed, true);
    gate.recordProbeOutcome(100000, false); // 1 failure -> 60s cooldown
    assert.equal(gate.canRunProbe(135000, true, true, false).allowed, false);
    assert.equal(gate.canRunProbe(161000, true, true, false).allowed, true);
    gate.recordProbeOutcome(161000, true); // success resets backoff to 30s
    assert.equal(gate.canRunProbe(192000, true, true, false).allowed, true);

    const dnsErr = ConnectionDiagnostics.classifyEndToEndOutcome(
      false,
      250,
      true,
      true,
      false,
      'DNS lookup failed for Bearer superSecretDnsTok',
      131000
    );
    assert.equal(dnsErr.status, 'DNS_ERROR');
    assert.equal(dnsErr.usedDirectFallback, false);
    assert.ok(!dnsErr.detail.includes('superSecretDnsTok'));
  });
});

describe('NotificationCardFormatter.ets (Lock-Screen Safe & Rate-Limited Notification Card)', () => {
  it('formats zero-credential card content with state, duration, speeds, cumulative traffic, and cancels on DISCONNECTED', () => {
    const { ConnectionState } = ProbeModels;
    const { NotificationCardFormatter } = NotificationCardFormatterMod;

    const connCard = NotificationCardFormatter.format({
      state: ConnectionState.CONNECTED,
      connectedDurationMs: 3665000,
      rxBytes: 2 * 1024 * 1024,
      txBytes: 512 * 1024,
      rxRateBps: 1536,
      txRateBps: 512,
      healthHint: '已验证'
    });
    assert.equal(connCard.shouldCancel, false);
    assert.equal(connCard.showDisconnectAction, true);
    assert.equal(connCard.showReconnectAction, true);
    assert.ok(connCard.title.includes('已验证'));
    assert.ok(connCard.text.includes('01:01:05'));
    assert.ok(connCard.text.includes('512 B/s'));
    assert.ok(connCard.text.includes('1.5 KB/s'));
    assert.ok(connCard.additionalText.includes('2.0 MB'));
    assert.ok(connCard.additionalText.includes('512.0 KB'));

    // First publish allowed even off-screen for state transitions
    assert.equal(
      NotificationCardFormatter.shouldPublishUpdate(null, connCard, 1000, 0, true, 3000),
      true
    );

    const updatedRate = NotificationCardFormatter.format({
      state: ConnectionState.CONNECTED,
      connectedDurationMs: 3670000,
      rxBytes: 3 * 1024 * 1024,
      txBytes: 512 * 1024,
      rxRateBps: 4096,
      txRateBps: 1024,
      healthHint: '已验证'
    });
    // Blocked off-screen when title state unchanged
    assert.equal(
      NotificationCardFormatter.shouldPublishUpdate(connCard, updatedRate, 10000, 1000, false, 3000),
      false
    );
    // Blocked within cooldown interval on-screen
    assert.equal(
      NotificationCardFormatter.shouldPublishUpdate(connCard, updatedRate, 2000, 1000, true, 3000),
      false
    );
    // Allowed after cooldown on-screen
    assert.equal(
      NotificationCardFormatter.shouldPublishUpdate(connCard, updatedRate, 5000, 1000, true, 3000),
      true
    );

    const discCard = NotificationCardFormatter.format({
      state: ConnectionState.DISCONNECTED,
      connectedDurationMs: 0,
      rxBytes: 0,
      txBytes: 0,
      rxRateBps: 0,
      txRateBps: 0
    });
    assert.equal(discCard.shouldCancel, true);
    assert.equal(
      NotificationCardFormatter.shouldPublishUpdate(connCard, discCard, 6000, 5000, false, 3000),
      true
    );

    const noTelemetryCard = NotificationCardFormatter.format({
      state: ConnectionState.CONNECTED,
      connectedDurationMs: 12000,
      rxBytes: 0,
      txBytes: 0,
      rxRateBps: 0,
      txRateBps: 0,
      hasTrafficData: false,
      healthHint: '待验证'
    });
    assert.ok(noTelemetryCard.text.includes('暂无数据'));
    assert.ok(!noTelemetryCard.text.includes('0 B/s'));
    assert.ok(noTelemetryCard.additionalText.includes('暂无数据'));
    assert.ok(!noTelemetryCard.additionalText.includes('0 B'));
  });
});

describe('NetworkEventCoalescer.ets (ClashBox #158 Anti-Storm & DNS Switch Coalescing)', () => {
  it('coalesces duplicate bursts, detects DNS signature shifts, skips VPN bearers, and ignores stale netLost', () => {
    const { NetworkEventCoalescer } = NetworkEventCoalescerMod;
    const c = new NetworkEventCoalescer();

    const first = c.evaluate('netAvailable', 101, ['WIFI'], 'wlan0:1:abcd');
    assert.equal(first.shouldNotifyCore, true);
    assert.equal(first.effectiveBearer, 'WIFI');
    assert.equal(first.effectiveNetId, 101);

    // Burst of identical netAvailable / netCapabilitiesChange callbacks on same (netId, bearer, dnsSig)
    const dup1 = c.evaluate('netCapabilitiesChange', 101, ['WIFI'], 'wlan0:1:abcd');
    const dup2 = c.evaluate('netAvailable', 101, ['WIFI'], 'wlan0:1:abcd');
    assert.equal(dup1.shouldNotifyCore, false);
    assert.ok(dup1.reason.startsWith('ignored_duplicate_'));
    assert.equal(dup2.shouldNotifyCore, false);

    // DNS property change on same Wi-Fi netId/bearer must notify core
    const dnsShift = c.evaluate('netCapabilitiesChange', 101, ['WIFI'], 'wlan0:2:ef12');
    assert.equal(dnsShift.shouldNotifyCore, true);
    assert.ok(dnsShift.reason.startsWith('dns_changed_'));

    // VPN TUN callback must never perturb physical network state
    const vpnCb = c.evaluate('netCapabilitiesChange', 200, ['VPN'], '');
    assert.equal(vpnCb.shouldNotifyCore, false);
    assert.equal(vpnCb.reason, 'ignored_vpn_bearer');

    // Handover to Cellular netId=102, then delayed netLost for old Wi-Fi netId=101
    const cellSwitch = c.evaluate('netCapabilitiesChange', 102, ['CELLULAR'], 'rmnet0:1:9988');
    assert.equal(cellSwitch.shouldNotifyCore, true);
    assert.equal(cellSwitch.effectiveBearer, 'CELLULAR');
    assert.equal(cellSwitch.effectiveNetId, 102);

    const staleLost = c.evaluate('netLost', 101, [], '');
    assert.equal(staleLost.shouldNotifyCore, false);
    assert.ok(staleLost.reason.startsWith('ignored_stale_netLost'));

    // Loss of active physical network fires once; duplicate offline events are coalesced
    const realLost = c.evaluate('netLost', 102, [], '');
    assert.equal(realLost.shouldNotifyCore, true);
    assert.equal(realLost.effectiveAvailable, false);

    const dupLost = c.evaluate('netLost', 102, [], '');
    const dupUnavail = c.evaluate('netUnavailable', 0, [], '');
    assert.equal(dupLost.shouldNotifyCore, false);
    assert.equal(dupUnavail.shouldNotifyCore, false);

    const stats = c.getStats();
    assert.equal(stats.effectiveSwitchCount, 3);
    assert.equal(stats.softDnsRouteResetCount, 1);
    assert.equal(stats.hardInterfaceResetCount, 3);
    assert.equal(stats.ignoredDuplicateCount, 4);
    assert.equal(stats.ignoredStaleLostCount, 1);
    assert.equal(stats.ignoredVpnCount, 1);
  });

  it('replays Stage 1 149ms triple cellular capability callbacks after airplane mode with only 1 restore notification', () => {
    const { NetworkEventCoalescer } = NetworkEventCoalescerMod;
    const c = new NetworkEventCoalescer();

    // Online Wi-Fi -> Airplane mode ON (netLost)
    assert.equal(c.evaluate('netAvailable', 100, ['WIFI'], 'd1', 'wlan0', 'r1').changeKind, 'HARD_SWITCH');
    assert.equal(c.evaluate('netLost', 100, [], '', '', '').changeKind, 'OFFLINE');

    // Airplane mode OFF: 08:37:34.792 / .861 / .941 (149ms span) triple CELLULAR capability callbacks
    const r1 = c.evaluate('netCapabilitiesChange', 108, ['CELLULAR'], 'd2', 'rmnet0', 'r2');
    const r2 = c.evaluate('netCapabilitiesChange', 108, ['CELLULAR'], 'd2', 'rmnet0', 'r2');
    const r3 = c.evaluate('netCapabilitiesChange', 108, ['CELLULAR'], 'd2', 'rmnet0', 'r2');
    assert.equal(r1.shouldNotifyCore, true);
    assert.equal(r1.changeKind, 'RESTORED');
    assert.equal(r1.coreNetPayload, 'CELLULAR|rmnet0|r2#d2');
    assert.equal(r2.shouldNotifyCore, false);
    assert.equal(r3.shouldNotifyCore, false);

    // Same netId route change -> SOFT_DNS_ROUTE (no hard interface reset)
    const routeShift = c.evaluate('netConnectionPropertiesChange', 108, ['CELLULAR'], 'd2', 'rmnet0', 'r3');
    assert.equal(routeShift.shouldNotifyCore, true);
    assert.equal(routeShift.changeKind, 'SOFT_DNS_ROUTE');

    const stats = c.getStats();
    assert.equal(stats.rawCallbackCount, 6);
    assert.equal(stats.effectiveSwitchCount, 3);
    assert.equal(stats.softDnsRouteResetCount, 1);
    assert.equal(stats.ignoredDuplicateCount, 2);
  });
});

describe('RetryScheduler.ets (Deterministic Fake-Clock Idempotency & Single-Timer Guard)', () => {
  it('deduplicates polled error snapshots, enforces max 1 active timer, and blocks stale generations or disposed fires', () => {
    const { RetryScheduler } = RetrySchedulerMod;
    let nextTimerId = 1;
    const timers = new Map();

    const scheduler = new RetryScheduler(
      (cb, delayMs) => {
        const id = nextTimerId++;
        timers.set(id, { delayMs, cb, cancelled: false });
        return id;
      },
      (id) => {
        const rec = timers.get(id);
        if (rec) {
          rec.cancelled = true;
        }
      }
    );

    scheduler.resetForGeneration(1);

    // 1. Idempotency guard across repeated 1.2s polling snapshots
    assert.equal(scheduler.markErrorProcessed('err:1:100:SOCKET_RESET'), true);
    assert.equal(scheduler.markErrorProcessed('err:1:100:SOCKET_RESET'), false);
    assert.equal(scheduler.markErrorProcessed('err:1:100:SOCKET_RESET'), false);
    scheduler.clearProcessedErrors();
    assert.equal(scheduler.markErrorProcessed('err:1:100:SOCKET_RESET'), true);

    // 2. Single-timer guard: scheduling a replacement timer cancels the prior timer
    let fires = 0;
    assert.equal(scheduler.schedule(1, 1500, () => { fires += 1; }), true);
    assert.equal(scheduler.schedule(1, 3000, () => { fires += 10; }), true);
    assert.equal(timers.get(1).cancelled, true);
    assert.equal(timers.get(2).cancelled, false);
    assert.equal(scheduler.hasPending(), true);

    timers.get(1).cb();
    assert.equal(fires, 0);
    timers.get(2).cb();
    assert.equal(fires, 10);
    assert.equal(scheduler.hasPending(), false);
    assert.equal(scheduler.getScheduledCount(), 2);
    assert.equal(scheduler.getExecutedCount(), 1);

    // 3. Stale-generation guard across resetForGeneration
    assert.equal(scheduler.schedule(1, 1500, () => { fires += 100; }), true);
    assert.equal(scheduler.schedule(2, 1500, () => { fires += 100; }), false); // wrong gen refused
    scheduler.resetForGeneration(2);
    assert.equal(timers.get(3).cancelled, true);
    timers.get(3).cb();
    assert.equal(fires, 10);

    // 4. Dispose cancels active timer and refuses subsequent scheduling
    assert.equal(scheduler.schedule(2, 2000, () => { fires += 1000; }), true);
    scheduler.dispose();
    assert.equal(timers.get(4).cancelled, true);
    assert.equal(scheduler.hasPending(), false);
    timers.get(4).cb();
    assert.equal(scheduler.schedule(2, 1000, () => { fires += 1; }), false);
    assert.equal(fires, 10);
  });
});

describe('GradedRecoveryExecutor.ets (4-Tier Real Recovery Invocation Replay)', () => {
  it('executes L1 outbound reset -> L2 core restart -> L3 TUN rebuild -> L4 user action with real handler call counts, offline pause, and stop/revoke isolation', () => {
    const { GradedRecoveryExecutor } = GradedRecoveryExecutorMod;
    let nextId = 1;
    const queue = [];
    const cancelled = new Set();

    let l1Calls = 0;
    let l2Calls = 0;
    let l3Calls = 0;
    let l4Calls = 0;
    let l1ShouldSucceed = false;
    let l2ShouldSucceed = false;
    let l3ShouldSucceed = false;

    const exec = new GradedRecoveryExecutor(
      {
        resetOutbound: () => {
          l1Calls += 1;
          return l1ShouldSucceed;
        },
        restartCore: () => {
          l2Calls += 1;
          return l2ShouldSucceed;
        },
        rebuildTunnel: () => {
          l3Calls += 1;
          return l3ShouldSucceed;
        },
        onTerminalFailure: () => {
          l4Calls += 1;
        }
      },
      {
        maxOutboundResets: 2,
        maxCoreRestarts: 2,
        maxTunRebuilds: 1,
        baseDelayMs: 1500,
        maxDelayMs: 60000
      },
      (cb, delayMs) => {
        const id = nextId++;
        queue.push({ id, delayMs, cb });
        return id;
      },
      (id) => {
        cancelled.add(id);
      }
    );

    const flushNext = () => {
      while (queue.length > 0) {
        const item = queue.shift();
        if (!cancelled.has(item.id)) {
          item.cb();
          return item.delayMs;
        }
      }
      return -1;
    };

    // Scenario A: Escalate all 4 tiers with exponential backoff, verifying duplicate error snapshot does NOT drain quota
    exec.startSession(10, true);
    const out1 = exec.reportFault(10, 'err:10:100:TUNNEL_STALL', 'TUNNEL_FAILURE', 'no rx bytes');
    assert.equal(out1.scheduled, true);
    assert.equal(out1.tier, 'LEVEL_1_OUTBOUND_RESET');
    assert.equal(out1.delayMs, 1500);

    // Repeated polling of identical error snapshot MUST NOT schedule extra task or burn quota
    const dupPoll = exec.reportFault(10, 'err:10:100:TUNNEL_STALL', 'TUNNEL_FAILURE', 'no rx bytes');
    assert.equal(dupPoll.scheduled, false);

    assert.equal(flushNext(), 1500); // L1 attempt 1 fails -> schedules L1 attempt 2 at 3000ms
    assert.equal(l1Calls, 1);
    assert.equal(l2Calls, 0);
    assert.equal(l3Calls, 0);

    assert.equal(flushNext(), 3000); // L1 attempt 2 fails -> escalates to L2 attempt 1 at 6000ms
    assert.equal(l1Calls, 2);
    assert.equal(l2Calls, 0);

    assert.equal(flushNext(), 6000); // L2 attempt 1 (reuses existing tunFd!) fails -> L2 attempt 2 at 12000ms
    assert.equal(l2Calls, 1);
    assert.equal(l3Calls, 0);

    assert.equal(flushNext(), 12000); // L2 attempt 2 fails -> escalates to L3 TUN rebuild at 24000ms
    assert.equal(l2Calls, 2);
    assert.equal(l3Calls, 0);

    assert.equal(flushNext(), 24000); // L3 TUN rebuild fails -> escalates immediately to L4 terminal failure
    assert.equal(l3Calls, 1);
    assert.equal(l4Calls, 1);
    assert.equal(exec.getStats().currentTier, 'LEVEL_4_USER_ACTION_REQUIRED');
    assert.equal(exec.getStats().duplicateErrorSkippedCount, 1);

    // Scenario B: Offline pauses dials (0 calls), online auto-resumes serially and succeeds on L1
    exec.startSession(11, false);
    l1ShouldSucceed = true;
    const beforeL1 = l1Calls;
    const offlineFault = exec.reportFault(11, 'err:11:200:NET', 'SOCKET_RESET', 'offline drop');
    assert.equal(offlineFault.scheduled, false);
    assert.equal(flushNext(), -1);
    assert.equal(l1Calls, beforeL1); // ZERO dials while offline!

    const resumed = exec.setNetworkAvailable(true);
    assert.equal(resumed.scheduled, true);
    assert.equal(resumed.delayMs, 0);
    assert.equal(flushNext(), 0);
    assert.equal(l1Calls, beforeL1 + 1); // L1 actually executed once and succeeded!

    // Scenario C: User manual stop / auth revoke cancels pending task -> 0 stale invocations
    exec.startSession(12, true);
    const beforeStopL1 = l1Calls;
    exec.reportFault(12, 'err:12:300:STALL', 'TUNNEL_FAILURE', 'before stop');
    exec.onUserManualStop();
    assert.equal(flushNext(), -1);
    assert.equal(l1Calls, beforeStopL1);

    exec.startSession(13, true);
    exec.reportFault(13, 'err:13:400:STALL', 'TUNNEL_FAILURE', 'before revoke');
    exec.onAuthorizationRevoked();
    assert.equal(flushNext(), -1);
    assert.equal(l1Calls, beforeStopL1);
  });
});


