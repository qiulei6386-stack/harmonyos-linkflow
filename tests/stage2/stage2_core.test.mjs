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
let ConnectionDiagnosticsMod;
let NotificationCardFormatterMod;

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
  const diagPath = transpileRelFile('core/ConnectionDiagnostics.ets', tmpDir);
  const notifPath = transpileRelFile('core/NotificationCardFormatter.ets', tmpDir);

  ProbeModels = await import(pathToFileURL(modelsPath).href);
  ConnectionStateMachineMod = await import(pathToFileURL(smPath).href);
  ProfileConfigManagerMod = await import(pathToFileURL(cfgPath).href);
  ReconnectPolicyMod = await import(pathToFileURL(recPath).href);
  TelemetryMetricsMod = await import(pathToFileURL(telPath).href);
  ConnectionDiagnosticsMod = await import(pathToFileURL(diagPath).href);
  NotificationCardFormatterMod = await import(pathToFileURL(notifPath).href);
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

    const screenOff = ReconnectPolicy.recommendedPowerTuning(false, 600);
    assert.equal(screenOff.powerMode, 'screen_off');
    assert.equal(screenOff.memLimitMb, 28);
    assert.equal(screenOff.uiPollingEnabled, false);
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

describe('ConnectionDiagnostics.ets (5-Layer Evidence & Bounded Probe Gate)', () => {
  it('keeps idle zero traffic delta as IDLE_UNKNOWN (never fake stall), rate-limits probes, and avoids direct fallback', () => {
    const { ConnectionDiagnostics, RateLimitedProbeGate } = ConnectionDiagnosticsMod;

    const idleTun = ConnectionDiagnostics.assessTunForwarding(1024, 512, 1024, 512, 0, false);
    assert.equal(idleTun.observationState, 'IDLE_UNKNOWN');

    const activeTun = ConnectionDiagnostics.assessTunForwarding(4096, 1024, 1024, 512, 0, true);
    assert.equal(activeTun.observationState, 'ACTIVE_FLOWING');
    assert.equal(activeTun.rxDeltaBytes, 3072);

    const degradedTun = ConnectionDiagnostics.assessTunForwarding(1024, 2048, 1024, 512, 0, true);
    assert.equal(degradedTun.observationState, 'DEGRADED');

    const gate = new RateLimitedProbeGate(30000);
    assert.equal(gate.canRunProbe(100000, false, true, false).allowed, false); // screen off blocked
    assert.equal(gate.canRunProbe(100000, true, false, false).allowed, false); // offline blocked
    assert.equal(gate.canRunProbe(100000, true, true, false).allowed, true);
    gate.recordProbeAttempt(100000);
    assert.equal(gate.canRunProbe(110000, true, true, false).allowed, false); // cooldown active
    assert.equal(gate.canRunProbe(131000, true, true, false).allowed, true);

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
  it('formats zero-credential card content, cancels on DISCONNECTED, and suppresses off-screen churn', () => {
    const { ConnectionState } = ProbeModels;
    const { NotificationCardFormatter } = NotificationCardFormatterMod;

    const connCard = NotificationCardFormatter.format({
      state: ConnectionState.CONNECTED,
      connectedDurationMs: 3665000,
      rxBytes: 2 * 1024 * 1024,
      txBytes: 512 * 1024,
      rxRateBps: 1536,
      txRateBps: 512
    });
    assert.equal(connCard.shouldCancel, false);
    assert.equal(connCard.showDisconnectAction, true);
    assert.equal(connCard.showReconnectAction, true);
    assert.ok(connCard.text.includes('01:01:05'));
    assert.ok(connCard.additionalText.includes('2.0 MB'));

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
      txRateBps: 1024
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
  });
});
