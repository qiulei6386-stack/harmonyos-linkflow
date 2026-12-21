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
let VpnEventProtocolMod;
let PowerPolicyEngineMod;
let EventLogBufferMod;
let SystemDiagnosticsParserMod;
let TunnelRebuildGuardMod;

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
  transpileRelFile('common/SplitScopeFingerprint.ets', tmpDir);
  const vpnProtoPath = transpileRelFile('common/VpnEventProtocol.ets', tmpDir);
  const logBufPath = transpileRelFile('common/EventLogBuffer.ets', tmpDir);
  const sysDiagPath = transpileRelFile('common/SystemDiagnosticsParser.ets', tmpDir);

  transpileRelFile('core/SmartRoutingRules.ets', tmpDir);
  const smPath = transpileRelFile('core/ConnectionStateMachine.ets', tmpDir);
  transpileRelFile('core/MiniBoxRoutingCompiler.ets', tmpDir);
  const cfgPath = transpileRelFile('core/ProfileConfigManager.ets', tmpDir);
  const recPath = transpileRelFile('core/ReconnectPolicy.ets', tmpDir);
  const powerPath = transpileRelFile('core/PowerPolicyEngine.ets', tmpDir);
  const telPath = transpileRelFile('core/TelemetryMetrics.ets', tmpDir);
  const ratePath = transpileRelFile('core/TrafficRateTracker.ets', tmpDir);
  const diagPath = transpileRelFile('core/ConnectionDiagnostics.ets', tmpDir);
  const notifPath = transpileRelFile('core/NotificationCardFormatter.ets', tmpDir);
  const coalescerPath = transpileRelFile('core/NetworkEventCoalescer.ets', tmpDir);
  const retryPath = transpileRelFile('core/RetryScheduler.ets', tmpDir);
  const gradedPath = transpileRelFile('core/GradedRecoveryExecutor.ets', tmpDir);
  const guardPath = transpileRelFile('core/TunnelRebuildGuard.ets', tmpDir);

  ProbeModels = await import(pathToFileURL(modelsPath).href);
  VpnEventProtocolMod = await import(pathToFileURL(vpnProtoPath).href);
  EventLogBufferMod = await import(pathToFileURL(logBufPath).href);
  SystemDiagnosticsParserMod = await import(pathToFileURL(sysDiagPath).href);
  ConnectionStateMachineMod = await import(pathToFileURL(smPath).href);
  ProfileConfigManagerMod = await import(pathToFileURL(cfgPath).href);
  ReconnectPolicyMod = await import(pathToFileURL(recPath).href);
  PowerPolicyEngineMod = await import(pathToFileURL(powerPath).href);
  TelemetryMetricsMod = await import(pathToFileURL(telPath).href);
  TrafficRateTrackerMod = await import(pathToFileURL(ratePath).href);
  ConnectionDiagnosticsMod = await import(pathToFileURL(diagPath).href);
  NotificationCardFormatterMod = await import(pathToFileURL(notifPath).href);
  NetworkEventCoalescerMod = await import(pathToFileURL(coalescerPath).href);
  RetrySchedulerMod = await import(pathToFileURL(retryPath).href);
  GradedRecoveryExecutorMod = await import(pathToFileURL(gradedPath).href);
  TunnelRebuildGuardMod = await import(pathToFileURL(guardPath).href);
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
    assert.equal(dryJson.log.disabled, true);
    assert.equal(dryJson.inbounds[0].auto_route, false);
    assert.equal(dryJson.inbounds[0].sniff, undefined);
    assert.equal(dryJson.certificate.store, 'mozilla');
    assert.equal(dryJson.dns.independent_cache, undefined);
    assert.equal(dryJson.dns.servers[0].detour, undefined);
    assert.equal(dryJson.route.auto_detect_interface, true);
    assert.equal(dryJson.route.rules[0].action, 'sniff');
    assert.equal(dryJson.route.rules[1].action, 'hijack-dns');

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
    assert.equal(obj.log.disabled, true);
    assert.equal(obj.inbounds[0].type, 'tun');
    assert.equal(obj.inbounds[0].auto_route, false);
    assert.equal(obj.inbounds[0].sniff, undefined);
    // sing-box v1.14.9 requires route.auto_detect_interface=true so common/dialer/default.go
    // invokes PlatformInterface.AutoDetectInterfaceControl(fd) -> OH_NetConn_BindSocket + offline abort gate.
    assert.equal(obj.route.auto_detect_interface, true);
    assert.equal(obj.route.default_domain_resolver, 'dns-bootstrap');
    assert.equal(obj.route.rules[0].action, 'sniff');
    assert.equal(obj.route.rules[1].action, 'hijack-dns');
    assert.equal(obj.certificate.store, 'mozilla');
    // sing-box 1.14+ deprecates setting detour='direct' on bootstrap DNS when direct has no options,
    // while dns-remote MUST still explicitly detour through 'proxy'.
    assert.equal(obj.dns.independent_cache, undefined);
    assert.equal(obj.dns.servers[0].detour, undefined);
    assert.equal(obj.dns.servers[1].detour, 'proxy');
  });

  it('parses VLESS REALITY (TCP/RAW, uTLS, Vision) URIs and rejects all malformed inputs', () => {
    const { ProfileConfigManager } = ProfileConfigManagerMod;
    const validUuid = '11111111-2222-3333-4444-555555555555';
    const validPbk = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijk012345';
    const validTcpVision = `vless://${validUuid}@edge.example.invalid:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.example.com&fp=chrome&pbk=${validPbk}&sid=a1b2c3d4&type=tcp#IgnoredFragment`;

    const parsed = ProfileConfigManager.parseRealityUri(validTcpVision);
    assert.ok(parsed !== null);
    assert.equal(parsed.protocol, 'vless');
    assert.equal(parsed.server, 'edge.example.invalid');
    assert.equal(parsed.serverPort, 443);
    assert.equal(parsed.serverName, 'www.example.com');
    assert.equal(parsed.reality.publicKey, validPbk);
    assert.equal(parsed.reality.shortId, 'a1b2c3d4');
    assert.equal(parsed.reality.fingerprint, 'chrome');
    assert.equal(parsed.reality.flow, 'xtls-rprx-vision');

    const built = ProfileConfigManager.buildSingBoxConfig(
      parsed,
      ProfileConfigManager.createDefaultDnsPolicy(),
      ProfileConfigManager.createDefaultTunRuntimeConfig()
    );
    assert.equal(built.valid, true);
    const out = JSON.parse(built.configJson).outbounds[0];
    assert.equal(out.type, 'vless');
    assert.equal(out.flow, 'xtls-rprx-vision');
    assert.equal(out.tls.utls.enabled, true);
    assert.equal(out.tls.utls.fingerprint, 'chrome');
    assert.equal(out.tls.reality.enabled, true);
    assert.equal(out.tls.reality.public_key, validPbk);
    assert.equal(out.tls.reality.short_id, 'a1b2c3d4');

    // RAW transport + empty Short ID + empty Flow + trailing '=' padding on pbk
    const validRawEmptySid = `vless://${validUuid}@edge.example.invalid:8443?security=reality&sni=cdn.example.com&fp=safari&pbk=${validPbk}=&type=raw`;
    const parsedRaw = ProfileConfigManager.parseRealityUri(validRawEmptySid);
    assert.ok(parsedRaw !== null);
    assert.equal(parsedRaw.reality.publicKey, validPbk);
    assert.equal(parsedRaw.reality.shortId, '');
    assert.equal(parsedRaw.reality.flow, '');

    // Reject all malformed REALITY URI edge cases
    const invalidCases = [
      `vless://${validUuid}@edge.example.invalid:443?security=reality&sni=www.example.com&pbk=${validPbk}&type=ws`,
      `vless://not-a-uuid@edge.example.invalid:443?security=reality&sni=www.example.com&pbk=${validPbk}&type=tcp`,
      `vless://${validUuid}@edge.example.invalid:443?security=reality&sni=1.2.3.4&pbk=${validPbk}&type=tcp`,
      `vless://${validUuid}@edge.example.invalid:443?security=reality&sni=www.example.com&pbk=shortkey&type=tcp`,
      `vless://${validUuid}@edge.example.invalid:443?security=reality&sni=www.example.com&pbk=${validPbk}&sid=abc&type=tcp`,
      `vless://${validUuid}@edge.example.invalid:443?security=reality&sni=www.example.com&pbk=${validPbk}&flow=xtls-rprx-direct&type=tcp`,
      `vless://${validUuid}@edge.example.invalid:443?security=reality&sni=www.example.com&pbk=${validPbk}&fp=unknownfp&type=tcp`,
      `vless://${validUuid}@edge.example.invalid:443?security=reality&sni=a.example.com&sni=b.example.com&pbk=${validPbk}&type=tcp`,
      `${validTcpVision}\nvless://${validUuid}@edge.example.invalid:443?security=reality&sni=www.example.com&pbk=${validPbk}&type=tcp`
    ];
    for (const bad of invalidCases) {
      assert.equal(ProfileConfigManager.parseRealityUri(bad), null, `Expected invalid URI to be rejected: ${bad}`);
    }
  });

  it('rejects unsafe auto_route=true and missing hijack-dns rules', () => {
    const { ProfileConfigManager } = ProfileConfigManagerMod;
    const unsafeJson = JSON.stringify({
      dns: { servers: [{ tag: 'd', type: 'udp', server: '8.8.8.8' }] },
      inbounds: [{ type: 'tun', tag: 'tun-in', address: ['10.88.0.2/24'], mtu: 1400, auto_route: true, stack: 'gvisor' }],
      outbounds: [{ type: 'direct', tag: 'direct' }],
      route: { auto_detect_interface: false, default_domain_resolver: 'd', final: 'direct', rules: [] }
    });
    const res = ProfileConfigManager.validateConfigJson(unsafeJson);
    assert.equal(res.valid, false);
    assert.ok(res.errors.some((e) => e.includes('auto_route')));
    assert.ok(res.errors.some((e) => e.includes('hijack-dns')));
    assert.ok(res.warnings.some((w) => w.includes('auto_detect_interface=false')));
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
  it('refusing an old generation cannot cancel the live retry, and its tick only runs once', () => {
    const { RetryScheduler } = RetrySchedulerMod;
    const cancelled = [];
    const queued = [];
    let fires = 0;
    const clock = new RetryScheduler(fn => queued.push(fn), id => cancelled.push(id));
    clock.resetForGeneration(9);
    assert.equal(clock.schedule(9, 1500, () => fires++), true);
    assert.equal(clock.schedule(8, 5, () => assert.fail('stale retry')), false);
    assert.equal(clock.hasPending(), true);
    assert.deepEqual(cancelled, []);
    queued[0]();
    queued[0]();
    assert.equal(fires, 1);
    assert.equal(clock.getExecutedCount(), 1);
    assert.equal(clock.hasPending(), false);
  });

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

describe('VpnEventProtocol.ets (Cross-Process Epoch Isolation & Redaction)', () => {
  it('drops stale epoch events and redacts secrets in serialized CommonEvent payloads', () => {
    const { VpnEventProtocol, VPN_EVENT_CODE_RUNNING } = VpnEventProtocolMod;
    assert.equal(VpnEventProtocol.shouldAcceptEvent(5, 5), true);
    assert.equal(VpnEventProtocol.shouldAcceptEvent(6, 5), true);
    assert.equal(VpnEventProtocol.shouldAcceptEvent(4, 5), false);
    assert.equal(VpnEventProtocol.shouldAcceptEvent(-1, 5), false);

    const raw = VpnEventProtocol.serializePayload({
      epoch: 7,
      requestId: 'req_7',
      code: VPN_EVENT_CODE_RUNNING,
      tunFd: 42,
      coreRunning: true,
      note: 'connected with Bearer secretTok123 and password=myPass999',
      sentAtMs: 1700000000000
    });
    assert.ok(!raw.includes('secretTok123'));
    assert.ok(!raw.includes('myPass999'));
    const parsed = VpnEventProtocol.parsePayload(raw);
    assert.equal(parsed.epoch, 7);
    assert.equal(parsed.tunFd, 42);
    assert.equal(parsed.coreRunning, true);
  });
});

describe('ConnectionDiagnostics.ets (7-Stage Verification & protectProcessNet Bypass Guard)', () => {
  it('blocks false-positive E2E probes on extension protectProcessNet, non-default-route, or zero TUN delta', () => {
    const { ConnectionDiagnostics } = ConnectionDiagnosticsMod;
    const { SplitTunnelMode, ConnectionState, createIdleVpnSnapshot, Stage1ProbePhase } = ProbeModels;

    // 1. Extension process uses protectProcessNet() -> MUST reject self-probe!
    const extElig = ConnectionDiagnostics.assessUiProbeChannelEligibility(
      true, SplitTunnelMode.ALL_APPS, [], 'com.linkflow.harmonyos.probe', true
    );
    assert.equal(extElig.eligible, false);
    assert.equal(extElig.reasonCode, 'PROTECTED_EXTENSION_BYPASS');

    // 2. Non-default-route probe mode -> UI traffic does not traverse tunnel
    const nonDefElig = ConnectionDiagnostics.assessUiProbeChannelEligibility(
      false, SplitTunnelMode.ALL_APPS, [], 'com.linkflow.harmonyos.probe', false
    );
    assert.equal(nonDefElig.eligible, false);
    assert.equal(nonDefElig.reasonCode, 'NO_DEFAULT_ROUTE');

    // 3. ALLOW_LIST missing self or BYPASS_LIST containing self -> rejected
    const allowMiss = ConnectionDiagnostics.assessUiProbeChannelEligibility(
      true, SplitTunnelMode.ALLOW_LIST, ['com.other.browser'], 'com.linkflow.harmonyos.probe', false
    );
    assert.equal(allowMiss.eligible, false);
    assert.equal(allowMiss.reasonCode, 'EXTERNAL_APP_REQUIRED');

    const bypassHit = ConnectionDiagnostics.assessUiProbeChannelEligibility(
      true, SplitTunnelMode.BYPASS_LIST, ['com.linkflow.harmonyos.probe'], 'com.linkflow.harmonyos.probe', false
    );
    assert.equal(bypassHit.eligible, false);
    assert.equal(bypassHit.reasonCode, 'SELF_IN_BYPASS_LIST');

    // 4. Eligible default-route ALL_APPS UI probe
    const okElig = ConnectionDiagnostics.assessUiProbeChannelEligibility(
      true, SplitTunnelMode.ALL_APPS, [], 'com.linkflow.harmonyos.probe', false
    );
    assert.equal(okElig.eligible, true);
    assert.equal(okElig.reasonCode, 'TUNNELED_UI_ALLOWED');

    // 5. Corroboration: HTTP 200 with ZERO TUN rx/tx growth MUST downgrade to CHANNEL_BYPASSED!
    const rawOk = {
      status: 'VERIFIED_EXPECTED_CHANNEL',
      latencyMs: 120,
      checkedAtMs: 5000,
      usedDirectFallback: false,
      detail: 'HTTP 200'
    };
    const bypassed = ConnectionDiagnostics.corroborateEndToEndWithTunDelta(rawOk, true, 1000, 1000, 1000, 1000);
    assert.equal(bypassed.status, 'CHANNEL_BYPASSED');
    assert.equal(bypassed.corroboratedByTunDelta, false);

    const corroborated = ConnectionDiagnostics.corroborateEndToEndWithTunDelta(rawOk, true, 1000, 1000, 2600, 1400);
    assert.equal(corroborated.status, 'VERIFIED_EXPECTED_CHANNEL');
    assert.equal(corroborated.corroboratedByTunDelta, true);

    // 6. Verify all 7 fine-grained verification stages
    const vpnSnap = createIdleVpnSnapshot();
    const hostApp = { lifecycleState: 'FOREGROUND', lastTransitionMs: 1000, uiVisible: true };

    const stageDisconnected = ConnectionDiagnostics.buildSnapshot(
      ConnectionState.DISCONNECTED, hostApp, vpnSnap, true, false, 0, '', '',
      ConnectionDiagnostics.assessTunForwarding(0, 0, 0, 0, 0, false),
      { status: 'UNTESTED', latencyMs: 0, checkedAtMs: 0, usedDirectFallback: false, detail: '' },
      null, 6000, true
    );
    assert.equal(stageDisconnected.healthAssessment.verificationStage, 'DISCONNECTED');

    vpnSnap.phase = Stage1ProbePhase.TUN_PROBE_ACTIVE;
    vpnSnap.extensionAlive = true;
    vpnSnap.tunFd = 45;
    vpnSnap.authorizationGranted = true;

    const stageEstablishing = ConnectionDiagnostics.buildSnapshot(
      ConnectionState.CONNECTING, hostApp, vpnSnap, true, false, 1, '', '',
      ConnectionDiagnostics.assessTunForwarding(0, 0, 0, 0, 0, false),
      { status: 'UNTESTED', latencyMs: 0, checkedAtMs: 0, usedDirectFallback: false, detail: '' },
      null, 6000, true
    );
    assert.equal(stageEstablishing.healthAssessment.verificationStage, 'ESTABLISHING');

    const stageCoreReady = ConnectionDiagnostics.buildSnapshot(
      ConnectionState.CONNECTED, hostApp, vpnSnap, true, true, 1, '', '',
      ConnectionDiagnostics.assessTunForwarding(0, 0, 0, 0, 0, false),
      { status: 'UNTESTED', latencyMs: 0, checkedAtMs: 0, usedDirectFallback: false, detail: '' },
      null, 6000, true
    );
    assert.equal(stageCoreReady.healthAssessment.verificationStage, 'CORE_READY');

    const stageVerifying = ConnectionDiagnostics.buildSnapshot(
      ConnectionState.CONNECTED, hostApp, vpnSnap, true, true, 1, '', '',
      ConnectionDiagnostics.assessTunForwarding(0, 0, 0, 0, 0, false),
      { status: 'VERIFYING', latencyMs: 0, checkedAtMs: 6000, usedDirectFallback: false, detail: '' },
      null, 6000, true
    );
    assert.equal(stageVerifying.healthAssessment.verificationStage, 'VERIFYING');

    const stageUsable = ConnectionDiagnostics.buildSnapshot(
      ConnectionState.CONNECTED, hostApp, vpnSnap, true, true, 1, '', '',
      ConnectionDiagnostics.assessTunForwarding(5000, 4000, 1000, 1000, 0, false),
      { status: 'VERIFIED_EXPECTED_CHANNEL', latencyMs: 95, checkedAtMs: 6000, usedDirectFallback: false, detail: 'HTTP 200' },
      null, 6500, true
    );
    assert.equal(stageUsable.healthAssessment.verificationStage, 'VERIFIED_USABLE');

    const stageIdle = ConnectionDiagnostics.buildSnapshot(
      ConnectionState.CONNECTED, hostApp, vpnSnap, true, true, 1, '', '',
      ConnectionDiagnostics.assessTunForwarding(5000, 4000, 5000, 4000, 0, false),
      { status: 'VERIFIED_EXPECTED_CHANNEL', latencyMs: 95, checkedAtMs: 6000, usedDirectFallback: false, detail: 'HTTP 200' },
      null, 120000, true
    );
    assert.equal(stageIdle.healthAssessment.verificationStage, 'IDLE_NO_TRAFFIC');
    assert.equal(stageIdle.healthAssessment.isFakeConnectionSuspected, false);

    const stageStalled = ConnectionDiagnostics.buildSnapshot(
      ConnectionState.CONNECTED, hostApp, vpnSnap, true, true, 1, '', '',
      ConnectionDiagnostics.assessTunForwarding(5000, 6000, 5000, 4000, 0, true),
      { status: 'TUNNEL_FAILURE', latencyMs: 5000, checkedAtMs: 120000, usedDirectFallback: false, detail: 'timeout' },
      null, 121000, true
    );
    assert.equal(stageStalled.healthAssessment.verificationStage, 'CONFIRMED_STALLED');
    assert.equal(stageStalled.healthAssessment.isFakeConnectionSuspected, true);
  });
});

describe('PowerPolicyEngine.ets (6 Independent Scenarios & Base Memory Preservation)', () => {
  it('distinguishes UI hidden (screen on) from screen off idle/active, offline, and power-save/thermal', () => {
    const { PowerPolicyEngine } = PowerPolicyEngineMod;

    // Scenario 1: Foreground visible -> normal, full user base limit (48 MiB), GOGC 50
    const s1 = PowerPolicyEngine.evaluate({
      isUiVisible: true, isScreenActive: true, systemPowerMode: 600, thermalLevel: 1,
      hasActiveTraffic: false, isPhysicalNetworkAvailable: true, userBaseMemLimitMb: 48, allowFreeOsMemoryOnDrop: true
    });
    assert.equal(s1.scenario, 'FOREGROUND_VISIBLE');
    assert.equal(s1.corePowerMode, 'normal');
    assert.equal(s1.effectiveMemLimitMb, 48);
    assert.equal(s1.effectiveGoGc, 50);
    assert.equal(s1.uiRefreshIntervalMs, 3000);

    // Scenario 2: UI hidden, screen STILL ON (other apps browsing) -> stops UI refresh, keeps full 48 MiB normal throughput!
    const s2 = PowerPolicyEngine.evaluate({
      isUiVisible: false, isScreenActive: true, systemPowerMode: 600, thermalLevel: 1,
      hasActiveTraffic: true, isPhysicalNetworkAvailable: true, userBaseMemLimitMb: 48, allowFreeOsMemoryOnDrop: true
    });
    assert.equal(s2.scenario, 'BACKGROUND_ACTIVE');
    assert.equal(s2.corePowerMode, 'normal');
    assert.equal(s2.effectiveMemLimitMb, 48);
    assert.equal(s2.uiRefreshIntervalMs, 0);
    assert.equal(s2.metricsSyncIntervalMs, 0);

    // Scenario 3: Screen OFF + active real transfer -> protects throughput with power_save (32 MiB/GOGC 30), no UI/decorative churn
    const s3 = PowerPolicyEngine.evaluate({
      isUiVisible: false, isScreenActive: false, systemPowerMode: 600, thermalLevel: 1,
      hasActiveTraffic: true, isPhysicalNetworkAvailable: true, userBaseMemLimitMb: 48, allowFreeOsMemoryOnDrop: true
    });
    assert.equal(s3.scenario, 'SCREEN_OFF_ACTIVE_TRAFFIC');
    assert.equal(s3.corePowerMode, 'power_save');
    assert.equal(s3.effectiveMemLimitMb, 32);
    assert.equal(s3.effectiveGoGc, 30);
    assert.equal(s3.allowOptionalProbes, false);

    // Scenario 4: Screen OFF + completely idle -> screen_off (28 MiB/GOGC 25), 60s batched log flush, A/B :nofree suffix respected
    const s4 = PowerPolicyEngine.evaluate({
      isUiVisible: false, isScreenActive: false, systemPowerMode: 600, thermalLevel: 0,
      hasActiveTraffic: false, isPhysicalNetworkAvailable: true, userBaseMemLimitMb: 48, allowFreeOsMemoryOnDrop: false
    });
    assert.equal(s4.scenario, 'SCREEN_OFF_IDLE');
    assert.equal(s4.corePowerMode, 'screen_off');
    assert.equal(s4.coreCommandMode, 'screen_off:nofree');
    assert.equal(s4.userBaseMemLimitMb, 48);
    assert.equal(s4.effectiveMemLimitMb, 28);
    assert.equal(s4.effectiveGoGc, 25);
    assert.equal(s4.logFlushIntervalMs, 60000);
    assert.equal(s4.allowDecorativeNotificationUpdates, false);

    // Scenario 5: Physical network offline -> pauses retries
    const s5 = PowerPolicyEngine.evaluate({
      isUiVisible: false, isScreenActive: true, systemPowerMode: 600, thermalLevel: 1,
      hasActiveTraffic: false, isPhysicalNetworkAvailable: false, userBaseMemLimitMb: 48, allowFreeOsMemoryOnDrop: true
    });
    assert.equal(s5.scenario, 'NETWORK_OFFLINE');
    assert.equal(s5.pauseRetriesOffline, true);
    assert.equal(s5.allowOptionalProbes, false);

    // Scenario 6: Elevated thermal level (HOT=3) or power-save mode (601) -> throttles optional work
    const s6 = PowerPolicyEngine.evaluate({
      isUiVisible: true, isScreenActive: true, systemPowerMode: 600, thermalLevel: 3,
      hasActiveTraffic: true, isPhysicalNetworkAvailable: true, userBaseMemLimitMb: 48, allowFreeOsMemoryOnDrop: true
    });
    assert.equal(s6.scenario, 'POWER_SAVE_OR_THERMAL');
    assert.equal(s6.corePowerMode, 'power_save');
    assert.equal(s6.effectiveMemLimitMb, 32);
    assert.equal(s6.allowOptionalProbes, false);

    // Restore back to normal -> user baseline 48 MiB fully restored
    const restored = PowerPolicyEngine.evaluate({
      isUiVisible: true, isScreenActive: true, systemPowerMode: 600, thermalLevel: 1,
      hasActiveTraffic: false, isPhysicalNetworkAvailable: true, userBaseMemLimitMb: 48, allowFreeOsMemoryOnDrop: true
    });
    assert.equal(restored.effectiveMemLimitMb, 48);
    assert.equal(restored.effectiveGoGc, 50);
  });
});

describe('EventLogBuffer.ets (Batched O(1) Logging & Snapshot Write Deduplication)', () => {
  it('batches routine info logs, flushes immediately on warn/error, and skips unchanged snapshot writes', () => {
    const { EventLogBuffer } = EventLogBufferMod;
    const { createDefaultExtensionSnapshot } = ProbeModels;

    const buf = new EventLogBuffer(4, 5000);
    // First event triggers initial flush (prevFlush === 0)
    const r0 = buf.enqueue({
      id: 'e0', timestampMs: 1000, category: 'vpn', source: 'extension', level: 'info', code: 0, message: 'init'
    }, 1000);
    assert.equal(r0.shouldFlushNow, true);
    assert.equal(buf.drainStream('extension', 1000).length, 1);

    // Subsequent info logs within 5s and < batch size 4 stay buffered (zero disk rewrite churn!)
    for (let i = 1; i <= 3; i++) {
      const r = buf.enqueue({
        id: `e${i}`, timestampMs: 1000 + i * 200, category: 'network', source: 'extension', level: 'info', code: 0, message: `info ${i}`
      }, 1000 + i * 200);
      assert.equal(r.shouldFlushNow, false);
    }
    assert.equal(buf.pendingCount('extension'), 3);

    // 4th info event reaches batch threshold -> flushes all 4 together!
    const r4 = buf.enqueue({
      id: 'e4', timestampMs: 2000, category: 'network', source: 'extension', level: 'info', code: 0, message: 'info 4'
    }, 2000);
    assert.equal(r4.shouldFlushNow, true);
    assert.equal(buf.drainStream('extension', 2000).length, 4);

    // Error/warn event flushes IMMEDIATELY regardless of interval or batch size
    const rErr = buf.enqueue({
      id: 'eErr', timestampMs: 2100, category: 'vpn', source: 'extension', level: 'error', code: -1,
      message: 'Bearer secret123 failure'
    }, 2100);
    assert.equal(rErr.shouldFlushNow, true);
    assert.ok(!rErr.sanitizedEvent.message.includes('secret123'));

    // Snapshot semantic deduplication: volatile updatedAtMs change alone skips disk write!
    const snapA = createDefaultExtensionSnapshot();
    snapA.generation = 2;
    snapA.tunFd = 31;
    snapA.updatedAtMs = 1000;
    const snapB = { ...snapA, updatedAtMs: 5000 };
    const snapC = { ...snapA, updatedAtMs: 6000, tunFd: -1 };

    assert.equal(buf.shouldWriteSnapshot('ext_snapshot', EventLogBuffer.buildExtensionSnapshotSignature(snapA)), true);
    assert.equal(buf.shouldWriteSnapshot('ext_snapshot', EventLogBuffer.buildExtensionSnapshotSignature(snapB)), false);
    assert.equal(buf.shouldWriteSnapshot('ext_snapshot', EventLogBuffer.buildExtensionSnapshotSignature(snapC)), true);

    const stats = buf.getIoStats();
    assert.equal(stats.snapshotWritesExecuted, 2);
    assert.equal(stats.snapshotWritesSkipped, 1);
    assert.equal(stats.logBatchFlushes, 2);
  });
});

describe('SystemDiagnosticsParser.ets (APP_KILLED Dual Timestamps, BATTERY_USAGE & LastExit)', () => {
  it('separates occurredAtMs from receivedAtMs on delayed next-launch APP_KILLED, enforces whitelist, and parses LastExit', () => {
    const { SystemDiagnosticsParser } = SystemDiagnosticsParserMod;
    const { TelemetryMetrics } = TelemetryMetricsMod;

    // Delayed APP_KILLED: occurred 8 hours earlier (Unix seconds), received next morning (ms), plus secret field outside whitelist
    const occurredSec = 1765900000;
    const receivedMs = occurredSec * 1000 + 8 * 3600 * 1000;
    const rawParams = JSON.stringify({
      time: occurredSec,
      reason: 'LOW_MEMORY_KILL',
      foreground: false,
      rss_memory: 29400,
      secret_token: 'SHOULD_NEVER_APPEAR_999',
      private_endpoint: 'https://secret.example.org/token=xyz'
    });
    const parsed = SystemDiagnosticsParser.parseAppEvent('APP_KILLED', rawParams, receivedMs);
    assert.equal(parsed.occurredAtMs, occurredSec * 1000);
    assert.equal(parsed.receivedAtMs, receivedMs);
    assert.equal(parsed.isDelayedDelivery, true);
    assert.equal(parsed.deliveryDelayMs, 8 * 3600 * 1000);
    assert.ok(parsed.appKilledRecord !== null);
    assert.equal(parsed.appKilledRecord.reason, 'LOW_MEMORY_KILL');
    assert.ok(!parsed.sanitizedSummary.includes('SHOULD_NEVER_APPEAR_999'));
    assert.ok(!parsed.sanitizedSummary.includes('secret.example.org'));

    // Missing time field must stay 0 (unknown) rather than faking receivedAtMs
    const missingTime = SystemDiagnosticsParser.parseAppEvent('APP_KILLED', '{"reason":"RSS_LIMIT"}', receivedMs);
    assert.equal(missingTime.occurredAtMs, 0);
    assert.equal(missingTime.receivedAtMs, receivedMs);

    // BATTERY_USAGE whitelisted breakdown
    const batt = SystemDiagnosticsParser.parseAppEvent(
      'BATTERY_USAGE',
      JSON.stringify({ time: receivedMs, background_energy: [12.34, 5.6], cpu_power: 1.5, network_power: 0.8, wifi_power: 0.4 }),
      receivedMs
    );
    assert.ok(batt.batteryUsageSummary.includes('background_energy=[12.34,5.6]'));
    assert.ok(batt.batteryUsageSummary.includes('network_power=0.8'));

    // LaunchParam LastExitReason + LastExitDetailInfo
    const exitSummary = SystemDiagnosticsParser.formatLastExitSummary(
      6,
      'killed with Bearer topSecretABC',
      { exitSubReason: 12, killReason: 'RESOURCE_OVERLIMIT', rss: 34000, pss: 28000, timestamp: occurredSec },
      receivedMs
    );
    assert.equal(exitSummary.exitReasonLabel, 'RESOURCE_CONTROL');
    assert.equal(exitSummary.occurredAtMs, occurredSec * 1000);
    assert.ok(!exitSummary.sanitizedSummary.includes('topSecretABC'));
    assert.ok(exitSummary.sanitizedSummary.includes('killReason=RESOURCE_OVERLIMIT'));

    // TelemetryMetrics attribution & diagnostics recording
    const tm = new TelemetryMetrics();
    tm.recordAppActiveProbe();
    tm.setLastExitSummary(exitSummary.sanitizedSummary);
    tm.recordAppKilled(parsed.appKilledRecord);
    tm.recordBatteryUsage(batt.batteryUsageSummary);
    const snap = tm.getSnapshot(receivedMs);
    assert.equal(snap.overheadAttribution.appLayerHeartbeatCount, 0);
    assert.equal(snap.overheadAttribution.coreAutoProbeCount, 0);
    assert.equal(snap.overheadAttribution.appActiveProbeCount, 1);
    assert.equal(snap.appKilledRecords.length, 1);
    assert.equal(snap.batteryUsageSummaries.length, 1);
    assert.ok(snap.lastExitSummary.includes('RESOURCE_CONTROL'));
  });
});

describe('Post-First-Device-Test Regressions (Dry-Run Watchdog, Fresh-Delta E2E, Secondary-Net Coalescing & Screen-Off Idle Cooldown)', () => {
  it('completes Dry-Run startup via confirmDryRunCoreReady without faking CONNECTED or leaving CONNECTING armed for watchdog', () => {
    const { ConnectionState } = ProbeModels;
    const { ConnectionStateMachine } = ConnectionStateMachineMod;

    const sm = new ConnectionStateMachine();
    const g1 = sm.beginConnecting('dry_sess_1', 'dry-run start', 1000);
    assert.equal(sm.getState(), ConnectionState.CONNECTING);

    // Rejects invalid fd or non-running core
    assert.equal(sm.confirmDryRunCoreReady(g1, -1, true, 'bad fd', 1010), false);
    assert.equal(sm.confirmDryRunCoreReady(g1, 41, false, 'core not running', 1015), false);
    assert.equal(sm.getState(), ConnectionState.CONNECTING);

    // Valid Dry-Run readiness exits CONNECTING -> DISCONNECTED while keeping tunFd & coreRunning=true (never faking CONNECTED!)
    assert.equal(sm.confirmDryRunCoreReady(g1, 41, true, 'dry-run active', 1050), true);
    const snap = sm.getSnapshot();
    assert.equal(snap.state, ConnectionState.DISCONNECTED);
    assert.equal(snap.tunFd, 41);
    assert.equal(snap.coreRunning, true);
    assert.equal(snap.dataPlaneVerified, false);

    // Idempotent repeat call & stale generation guard
    assert.equal(sm.confirmDryRunCoreReady(g1, 41, true, 'dry-run active', 1100), true);
    assert.equal(sm.confirmDryRunCoreReady(g1 - 1, 41, true, 'stale', 1150), false);
  });

  it('blocks historical cumulative traffic false-positives in external app verification and requires fresh same-session bidirectional delta', () => {
    const { ConnectionDiagnostics } = ConnectionDiagnosticsMod;

    // 1. No pre-request baseline -> rejected even if cumulative session traffic is huge
    const noBase = ConnectionDiagnostics.evaluateExternalAppVerification(
      null, 5, 1, true, true, true, 1800000, 193000, true, 250, 'browser', 5000
    );
    assert.equal(noBase.status, 'CHANNEL_BYPASSED');
    assert.equal(noBase.corroboratedByTunDelta, false);

    const base = { generation: 5, coreSessionId: 1, beforeRxBytes: 1800000, beforeTxBytes: 193000, capturedAtMs: 4000 };

    // 2. Historical cumulative traffic with zero fresh delta on new request -> rejected!
    const zeroDelta = ConnectionDiagnostics.evaluateExternalAppVerification(
      base, 5, 1, true, true, true, 1800000, 193000, true, 180, 'cached page', 5100
    );
    assert.equal(zeroDelta.status, 'CHANNEL_BYPASSED');
    assert.equal(zeroDelta.corroboratedByTunDelta, false);

    // 3. Stale baseline from older session -> rejected!
    const staleSess = ConnectionDiagnostics.evaluateExternalAppVerification(
      base, 6, 2, true, true, true, 1900000, 210000, true, 180, 'after reconnect', 5200
    );
    assert.equal(staleSess.status, 'CHANNEL_BYPASSED');

    // 4. Dead TUN channel -> TUNNEL_FAILURE!
    const deadTun = ConnectionDiagnostics.evaluateExternalAppVerification(
      base, 5, 1, true, false, true, 1850000, 200000, true, 180, 'tun exited', 5300
    );
    assert.equal(deadTun.status, 'TUNNEL_FAILURE');

    // 5. Unmatched expected exit (direct bypass fallback) -> CHANNEL_BYPASSED with usedDirectFallback=true!
    const directBypass = ConnectionDiagnostics.evaluateExternalAppVerification(
      base, 5, 1, true, true, true, 1850000, 200000, false, 180, 'direct exit', 5400
    );
    assert.equal(directBypass.status, 'CHANNEL_BYPASSED');
    assert.equal(directBypass.usedDirectFallback, true);

    // 6. Same session + live core/TUN + positive fresh bidirectional delta + expected exit -> VERIFIED_EXPECTED_CHANNEL!
    const ok = ConnectionDiagnostics.evaluateExternalAppVerification(
      base, 5, 1, true, true, true, 1850000, 200000, true, 240, 'Google uncached', 5500
    );
    assert.equal(ok.status, 'VERIFIED_EXPECTED_CHANNEL');
    assert.equal(ok.corroboratedByTunDelta, true);
    assert.ok(ok.detail.includes('+tx=7000B/+rx=50000B'));
  });

  it('filters secondary non-default physical networks and absorbs initial DNS/route enrichment across 3 switch rounds', () => {
    const { NetworkEventCoalescer } = NetworkEventCoalescerMod;
    const c = new NetworkEventCoalescer();

    // Initial Wi-Fi attaches without DNS/route properties yet, then initial properties arrive -> NO duplicate soft reset!
    const init = c.evaluate('netAvailable', 101, ['WIFI'], '', 'wlan0', '', true);
    assert.equal(init.shouldNotifyCore, true);
    assert.equal(init.changeKind, 'HARD_SWITCH');
    const enrich = c.evaluate('netConnectionPropertiesChange', 101, ['WIFI'], 'd1:aaa', 'wlan0', 'r1:bbb', true);
    assert.equal(enrich.shouldNotifyCore, false);

    // Secondary cellular netId=102 announces properties & non-default capability while Wi-Fi 101 is still default -> IGNORED!
    const secProps = c.evaluate('netConnectionPropertiesChange', 102, ['CELLULAR'], 'd2:ccc', 'rmnet0', 'r2:ddd', false);
    const secCap = c.evaluate('netCapabilitiesChange', 102, ['CELLULAR'], 'd2:ccc', 'rmnet0', 'r2:ddd', false);
    assert.equal(secProps.shouldNotifyCore, false);
    assert.equal(secCap.shouldNotifyCore, false);

    // 3 continuous full handover cycles (Cellular -> Offline -> Wi-Fi)
    let id = 200;
    for (let round = 0; round < 3; round++) {
      const cellId = id++;
      const wifiId = id++;
      assert.equal(c.evaluate('netAvailable', cellId, ['CELLULAR'], `dc${round}`, 'rmnet0', `rc${round}`, true).changeKind, 'HARD_SWITCH');
      assert.equal(c.evaluate('netLost', cellId, [], '', '', '', true).changeKind, 'OFFLINE');
      assert.equal(c.evaluate('netAvailable', wifiId, ['WIFI'], `dw${round}`, 'wlan0', `rw${round}`, true).changeKind, 'RESTORED');
    }

    const st = c.getStats();
    assert.equal(st.ignoredSecondaryNetCount, 2);
    assert.equal(st.softDnsRouteResetCount, 0);
    // 1 initial + 3 * (CELL + OFFLINE + WIFI) = 10 exact physical transitions
    assert.equal(st.effectiveSwitchCount, 10);
    assert.equal(st.hardInterfaceResetCount, 10);
  });

  it('distinguishes idle long-lived sockets from active byte transfer and schedules one-shot screen-off idle cooldown', () => {
    const { PowerPolicyEngine } = PowerPolicyEngineMod;

    // 1. User browses until t=100000 (bytes moved), then locks screen at t=105000 (5s later, no new bytes yet)
    const atLock = PowerPolicyEngine.evaluateTrafficActivity(
      2000000, 200000, 2000000, 200000, 100000, 105000, false, true
    );
    assert.equal(atLock.hasActiveTraffic, true);
    assert.equal(atLock.bytesMoved, false);
    assert.equal(atLock.shouldScheduleIdleCooldown, true);
    assert.equal(atLock.idleCooldownDelayMs, 15500);

    const lockDecision = PowerPolicyEngine.evaluate({
      isUiVisible: false, isScreenActive: false, systemPowerMode: 600, thermalLevel: 0,
      hasActiveTraffic: atLock.hasActiveTraffic, isPhysicalNetworkAvailable: true,
      userBaseMemLimitMb: 40, allowFreeOsMemoryOnDrop: true
    });
    assert.equal(lockDecision.scenario, 'SCREEN_OFF_ACTIVE_TRAFFIC');
    assert.equal(lockDecision.effectiveMemLimitMb, 32);

    // 2. One-shot cooldown fires at t=120500 (>20s after last real byte movement), even if idle TCP sockets remain open!
    const afterCooldown = PowerPolicyEngine.evaluateTrafficActivity(
      2000000, 200000, 2000000, 200000, atLock.nextLastTrafficActiveAtMs, 120500, false, true
    );
    assert.equal(afterCooldown.hasActiveTraffic, false);
    assert.equal(afterCooldown.shouldScheduleIdleCooldown, false);
    assert.equal(afterCooldown.idleCooldownDelayMs, 0);

    const idleDecision = PowerPolicyEngine.evaluate({
      isUiVisible: false, isScreenActive: false, systemPowerMode: 600, thermalLevel: 0,
      hasActiveTraffic: afterCooldown.hasActiveTraffic, isPhysicalNetworkAvailable: true,
      userBaseMemLimitMb: 40, allowFreeOsMemoryOnDrop: true
    });
    assert.equal(idleDecision.scenario, 'SCREEN_OFF_IDLE');
    assert.equal(idleDecision.corePowerMode, 'screen_off');
    assert.equal(idleDecision.effectiveMemLimitMb, 28);
    assert.equal(idleDecision.effectiveGoGc, 25);

    // 3. Screen wakes back ON -> never schedules cooldown, restores baseline 40 MiB
    const onWake = PowerPolicyEngine.evaluateTrafficActivity(
      2005000, 201000, 2000000, 200000, afterCooldown.nextLastTrafficActiveAtMs, 180000, true, true
    );
    assert.equal(onWake.hasActiveTraffic, true);
    assert.equal(onWake.shouldScheduleIdleCooldown, false);
  });
});

describe('Round 2 P0 Recovery Escalation Reproduction & Regression (Groups A, B, C)', () => {
  function createHarness(configOverrides = {}) {
    const { GradedRecoveryExecutor } = GradedRecoveryExecutorMod;
    let nowMs = 1_000_000;
    let nextTimerId = 1;
    const queue = [];
    const cancelled = new Set();
    const calls = { l1: 0, l2: 0, l3: 0, l4: 0, order: [], terminalErrors: [] };
    const behavior = { l1Ok: true, l2Ok: true, l3Ok: true };

    const exec = new GradedRecoveryExecutor(
      {
        resetOutbound: (reason, gen) => {
          calls.l1 += 1;
          calls.order.push(`L1:${gen}:${reason}`);
          return behavior.l1Ok;
        },
        restartCore: (reason, gen) => {
          calls.l2 += 1;
          calls.order.push(`L2:${gen}:${reason}`);
          return behavior.l2Ok;
        },
        rebuildTunnel: (reason, gen) => {
          calls.l3 += 1;
          calls.order.push(`L3:${gen}:${reason}`);
          return behavior.l3Ok;
        },
        onTerminalFailure: (code, reason, gen) => {
          calls.l4 += 1;
          calls.order.push(`L4:${gen}:${code}`);
          calls.terminalErrors.push({ code, reason, gen });
        }
      },
      {
        maxOutboundResets: 2,
        maxCoreRestarts: 2,
        maxTunRebuilds: 1,
        baseDelayMs: 1500,
        maxDelayMs: 60000,
        rateLimitWindowMs: 300000,
        maxExecutionsPerWindow: 6,
        minInterEpisodeCooldownMs: 3000,
        ...configOverrides
      },
      (cb, delayMs) => {
        const id = nextTimerId++;
        queue.push({ id, delayMs, cb });
        return id;
      },
      (id) => {
        cancelled.add(id);
      },
      () => nowMs
    );

    const flushNext = () => {
      while (queue.length > 0) {
        const item = queue.shift();
        if (!cancelled.has(item.id)) {
          nowMs += Math.max(0, item.delayMs);
          item.cb();
          return item.delayMs;
        }
      }
      return -1;
    };

    const advanceMs = (ms) => {
      nowMs += ms;
    };

    return { exec, calls, behavior, flushNext, advanceMs, getNow: () => nowMs };
  }

  it('Group A: 12 consecutive healthy Wi-Fi <-> Cellular & airplane-mode switches never trigger L1/L2/L3 recovery escalation', () => {
    const h = createHarness();
    h.exec.startSession(32, true);

    // Reproduces Round 2 device pattern: 12 independent switches (each with offline gap + restore)
    for (let round = 1; round <= 12; round++) {
      const off = h.exec.setNetworkAvailable(false);
      assert.equal(off.scheduled, false);
      h.advanceMs(20000);
      const on = h.exec.setNetworkAvailable(true);
      assert.equal(on.scheduled, false, `round ${round}: healthy network restore must not schedule fault recovery`);
      assert.equal(h.flushNext(), -1);
      h.advanceMs(60000);
    }

    assert.equal(h.calls.l1, 0);
    assert.equal(h.calls.l2, 0);
    assert.equal(h.calls.l3, 0);
    assert.equal(h.calls.l4, 0);
    assert.equal(h.exec.getStats().episodeStage, 'IDLE');
  });

  it('Group A2: 12 independent transient faults spaced over time stay at L1 after fresh business recovery, while rapid storms hit global rate limit', () => {
    const h = createHarness({ rateLimitWindowMs: 300000, maxExecutionsPerWindow: 6 });
    h.exec.startSession(40, true);

    // 12 independent faults separated by 10 minutes each, each genuinely recovering with fresh business evidence
    for (let ep = 1; ep <= 12; ep++) {
      h.advanceMs(600000);
      const out = h.exec.reportFault(40, `ep:${ep}:transient`, 'SOCKET_RESET', `transient_ep_${ep}`);
      assert.equal(out.scheduled, true);
      assert.equal(out.tier, 'LEVEL_1_OUTBOUND_RESET', `episode ${ep} must start fresh at L1, not escalate`);
      assert.ok(h.flushNext() >= 0);

      // Command returned true, but episode MUST still await fresh business recovery!
      assert.equal(h.exec.getStats().episodeStage, 'AWAITING_VERIFICATION');

      // Idle zero traffic or direct fallback MUST NOT confirm recovery
      assert.equal(h.exec.confirmBusinessRecovery({
        generation: 40,
        coreRunning: true,
        tunChannelAlive: true,
        networkAvailable: true,
        freshBidirectionalTraffic: false,
        verifiedEndToEnd: false,
        usedDirectFallback: false,
        verifiedAtMs: h.getNow()
      }), false);
      assert.equal(h.exec.confirmBusinessRecovery({
        generation: 40,
        coreRunning: true,
        tunChannelAlive: true,
        networkAvailable: true,
        freshBidirectionalTraffic: true,
        verifiedEndToEnd: true,
        usedDirectFallback: true,
        verifiedAtMs: h.getNow()
      }), false);

      // Genuine fresh bidirectional TUN traffic confirms business recovery and resets episode attempts
      assert.equal(h.exec.confirmBusinessRecovery({
        generation: 40,
        coreRunning: true,
        tunChannelAlive: true,
        networkAvailable: true,
        freshBidirectionalTraffic: true,
        verifiedEndToEnd: false,
        usedDirectFallback: false,
        verifiedAtMs: h.getNow()
      }), true);
      assert.equal(h.exec.getStats().episodeStage, 'IDLE');
    }

    assert.equal(h.calls.l1, 12);
    assert.equal(h.calls.l2, 0);
    assert.equal(h.calls.l3, 0);
    assert.equal(h.calls.l4, 0);
    assert.equal(h.exec.getStats().episodesRecoveredCount, 12);

    // Now simulate a rapid storm of 7 independent faults inside one 5-minute window -> global rate limiter trips!
    h.exec.startSession(41, true);
    for (let i = 1; i <= 6; i++) {
      h.advanceMs(5000);
      const r = h.exec.reportFault(41, `storm:${i}`, 'SOCKET_RESET', `storm_${i}`);
      assert.equal(r.scheduled, true);
      assert.ok(h.flushNext() >= 0);
      assert.equal(h.exec.confirmBusinessRecovery({
        generation: 41,
        coreRunning: true,
        tunChannelAlive: true,
        networkAvailable: true,
        freshBidirectionalTraffic: true,
        verifiedEndToEnd: true,
        usedDirectFallback: false,
        verifiedAtMs: h.getNow()
      }), true);
    }
    h.advanceMs(5000);
    const storm7 = h.exec.reportFault(41, 'storm:7', 'SOCKET_RESET', 'storm_7');
    assert.equal(storm7.scheduled, false);
    assert.equal(storm7.tier, 'LEVEL_4_USER_ACTION_REQUIRED');
    assert.equal(h.calls.l4, 1);
    assert.ok(h.exec.getStats().rateLimitedCount >= 1);
  });

  it('Group B: single persistent upstream outage escalates L1(2x) -> L2(2x) -> L3(1x) -> L4 terminal failure with NO L3->L1 infinite loop', () => {
    const h = createHarness({ maxExecutionsPerWindow: 20 });
    h.exec.startSession(50, true);

    // Every recovery command succeeds locally (core restarts, TUN rebuilds),
    // yet real upstream remains dead so business recovery is NEVER confirmed!
    const expectedTiers = [
      'LEVEL_1_OUTBOUND_RESET',
      'LEVEL_1_OUTBOUND_RESET',
      'LEVEL_2_CORE_RESTART',
      'LEVEL_2_CORE_RESTART',
      'LEVEL_3_TUN_REBUILD'
    ];
    for (let i = 0; i < expectedTiers.length; i++) {
      h.advanceMs(5000);
      const out = h.exec.reportFault(50, `persist:${i}`, 'TUNNEL_FAILURE', `upstream_down_${i}`);
      assert.equal(out.scheduled, true);
      assert.equal(out.tier, expectedTiers[i]);
      assert.ok(h.flushNext() >= 0);

      if (expectedTiers[i] === 'LEVEL_3_TUN_REBUILD') {
        // Async L3 rebuild remains genuinely in RECOVERY_IN_FLIGHT until onTunnelRebuildOutcome arrives.
        assert.equal(h.exec.getStats().episodeStage, 'RECOVERY_IN_FLIGHT');
        assert.equal(h.exec.getStats().recoveryInFlight, true);
        // Calling markHealthy() (e.g. during L3 initializeProbeTunnel) MUST NOT clear an unresolved fault!
        h.exec.markHealthy();
        assert.equal(h.exec.getStats().hasActiveFault, true);
        assert.equal(h.exec.getStats().episodeStage, 'RECOVERY_IN_FLIGHT');
        h.advanceMs(500);
        assert.equal(h.exec.onTunnelRebuildOutcome(50, true, 'completed'), true);
      }
      assert.equal(h.exec.getStats().episodeStage, 'AWAITING_VERIFICATION');

      // Calling markHealthy() MUST NOT clear an unresolved fault!
      h.exec.markHealthy();
      assert.equal(h.exec.getStats().hasActiveFault, true);
    }

    // 6th fault in the same unresolved episode MUST escalate to L4 terminal failure (NOT loop back to L1!)
    h.advanceMs(5000);
    const terminal = h.exec.reportFault(50, 'persist:5', 'TUNNEL_FAILURE', 'still_down_after_L3');
    assert.equal(terminal.scheduled, false);
    assert.equal(terminal.tier, 'LEVEL_4_USER_ACTION_REQUIRED');
    assert.equal(h.calls.l1, 2);
    assert.equal(h.calls.l2, 2);
    assert.equal(h.calls.l3, 1);
    assert.equal(h.calls.l4, 1);
    assert.equal(h.exec.getStats().episodeStage, 'TERMINAL_FAILURE');

    // Further faults after terminal failure MUST NOT restart recovery loop
    const afterTerminal = h.exec.reportFault(50, 'persist:6', 'TUNNEL_FAILURE', 'post_terminal');
    assert.equal(afterTerminal.scheduled, false);
    assert.equal(h.calls.l1, 2);
    assert.equal(h.calls.l4, 1);
  });

  it('Group C: handles stale generations, mid-switch stop/revoke, offline pause during active fault, and blocks cross-core-restart byte subtraction', () => {
    const h = createHarness();
    h.exec.startSession(60, true);

    // 1. Stale generation fault & business recovery confirmation rejected
    assert.equal(h.exec.reportFault(59, 'stale:1', 'SOCKET_RESET', 'old_gen').scheduled, false);
    assert.equal(h.exec.confirmBusinessRecovery({
      generation: 59,
      coreRunning: true,
      tunChannelAlive: true,
      networkAvailable: true,
      freshBidirectionalTraffic: true,
      verifiedEndToEnd: true,
      usedDirectFallback: false,
      verifiedAtMs: h.getNow()
    }), false);

    // 2. Real fault deferred when network goes offline mid-episode, auto-resumes ONCE when back online
    const f1 = h.exec.reportFault(60, 'active:1', 'SOCKET_RESET', 'real_fault');
    assert.equal(f1.scheduled, true);
    h.exec.setNetworkAvailable(false);
    assert.equal(h.exec.getStats().episodeStage, 'OFFLINE_PAUSED');
    assert.equal(h.flushNext(), -1); // Cancelled while offline -> zero dials!
    assert.equal(h.calls.l1, 0);

    const resume = h.exec.setNetworkAvailable(true);
    assert.equal(resume.scheduled, true);
    assert.equal(resume.tier, 'LEVEL_1_OUTBOUND_RESET');
    // Duplicate trigger while task is pending MUST be coalesced (no concurrent recovery tasks)
    const concurrent = h.exec.reportFault(60, 'active:2', 'SOCKET_RESET', 'concurrent_fault');
    assert.equal(concurrent.scheduled, false);
    assert.ok(h.flushNext() >= 0);
    assert.equal(h.calls.l1, 1);

    // 3. Manual stop and auth revocation mid-switch cancel pending recovery and refuse resumption
    h.exec.reportFault(60, 'active:3', 'SOCKET_RESET', 'before_stop');
    h.exec.onUserManualStop();
    assert.equal(h.exec.setNetworkAvailable(false).scheduled, false);
    assert.equal(h.exec.setNetworkAvailable(true).scheduled, false);
    assert.equal(h.flushNext(), -1);
    assert.equal(h.calls.l1, 1);

    h.exec.startSession(61, true);
    h.exec.reportFault(61, 'active:4', 'SOCKET_RESET', 'before_revoke');
    h.exec.onAuthorizationRevoked();
    assert.equal(h.exec.setNetworkAvailable(true).scheduled, false);
    assert.equal(h.flushNext(), -1);
    assert.equal(h.calls.l1, 1);

    // 4. Same outer VPN generation with core restart (coreSessionId 1 -> 2) MUST NOT subtract bytes across restart!
    const { TrafficRateTracker } = TrafficRateTrackerMod;
    const tracker = new TrafficRateTracker();
    const s1 = tracker.update(100000, 50000, 1000, 1);
    assert.equal(s1.rxBytes, 100000);
    const s2 = tracker.update(140000, 70000, 3000, 1);
    assert.equal(s2.rxDeltaBytes, 40000);
    assert.equal(s2.txDeltaBytes, 20000);
    assert.equal(s2.counterEpochChanged, false);

    // Core hot-restarted (coreSessionId 1 -> 2) and counters reset to lower OR higher values:
    const sAfterRestart = tracker.update(18000, 9000, 5000, 2);
    assert.equal(sAfterRestart.counterEpochChanged, true);
    assert.equal(sAfterRestart.rxDeltaBytes, 0);
    assert.equal(sAfterRestart.txDeltaBytes, 0);
    assert.equal(sAfterRestart.rxRateBps, 0);
    assert.equal(sAfterRestart.txRateBps, 0);
    // Subsequent sample within coreSessionId=2 computes clean positive delta again
    const sAfterRestartNext = tracker.update(38000, 19000, 7000, 2);
    assert.equal(sAfterRestartNext.counterEpochChanged, false);
    assert.equal(sAfterRestartNext.rxDeltaBytes, 20000);
    assert.equal(sAfterRestartNext.txDeltaBytes, 10000);

    // 5. ConnectionDiagnostics.corroborateEndToEndWithTunDelta & assessTunForwarding MUST reject cross-core-session subtraction
    const { ConnectionDiagnostics } = ConnectionDiagnosticsMod;
    const rawOk = {
      status: 'VERIFIED_EXPECTED_CHANNEL',
      latencyMs: 120,
      checkedAtMs: 9000,
      usedDirectFallback: false,
      detail: 'HTTP 200'
    };
    const crossSession = ConnectionDiagnostics.corroborateEndToEndWithTunDelta(
      rawOk, true, 10000, 5000, 30000, 15000, 1, 2
    );
    assert.equal(crossSession.status, 'CHANNEL_BYPASSED');
    assert.equal(crossSession.corroboratedByTunDelta, false);

    const epochTun = ConnectionDiagnostics.assessTunForwarding(18000, 9000, 100000, 50000, 0, true, 0, true);
    assert.equal(epochTun.rxDeltaBytes, 0);
    assert.equal(epochTun.txDeltaBytes, 0);
    assert.equal(epochTun.observationState, 'IDLE_UNKNOWN');

    // 6. Out-of-order / duplicate network events coupled with GradedRecoveryExecutor produce zero spurious escalations
    const { NetworkEventCoalescer } = NetworkEventCoalescerMod;
    const coalescer = new NetworkEventCoalescer();
    h.exec.startSession(62, true);
    const l1BeforeNet = h.calls.l1;
    const l2BeforeNet = h.calls.l2;
    const l3BeforeNet = h.calls.l3;

    const seq = [
      coalescer.evaluate('netAvailable', 301, ['WIFI'], 'd1', 'wlan0', 'r1', true),
      coalescer.evaluate('netCapabilitiesChange', 301, ['WIFI'], 'd1', 'wlan0', 'r1', true), // duplicate
      coalescer.evaluate('netAvailable', 302, ['CELLULAR'], 'd2', 'rmnet0', 'r2', true),    // handover to Cell
      coalescer.evaluate('netLost', 301, [], '', '', '', true),                             // late out-of-order netLost for old Wi-Fi!
      coalescer.evaluate('netAvailable', 302, ['CELLULAR'], 'd2', 'rmnet0', 'r2', true)     // duplicate
    ];
    for (const dec of seq) {
      if (dec.changeKind === 'OFFLINE') {
        h.exec.setNetworkAvailable(false);
      } else if (dec.changeKind === 'RESTORED' || dec.changeKind === 'HARD_SWITCH') {
        h.exec.setNetworkAvailable(true);
      }
    }
    assert.equal(coalescer.getStats().ignoredStaleLostCount, 1);
    assert.equal(coalescer.getStats().ignoredDuplicateCount, 2);
    assert.equal(h.calls.l1, l1BeforeNet);
    assert.equal(h.calls.l2, l2BeforeNet);
    assert.equal(h.calls.l3, l3BeforeNet);

    // 7. Async L3 TUN rebuild failure reported via onTunnelRebuildOutcome escalates cleanly to L4 (no loop!)
    const l4BeforeL3Fail = h.calls.l4;
    const fL3 = h.exec.reportFault(62, 'l3fail:1', 'ERR_TUN_LOST', 'tun_lost', 'LEVEL_3_TUN_REBUILD');
    assert.equal(fL3.scheduled, true);
    assert.equal(fL3.tier, 'LEVEL_3_TUN_REBUILD');
    assert.ok(h.flushNext() >= 0);
    assert.equal(h.exec.getStats().episodeStage, 'RECOVERY_IN_FLIGHT');
    assert.equal(h.exec.getStats().recoveryInFlight, true);
    // Stale generation outcome ignored
    assert.equal(h.exec.onTunnelRebuildOutcome(61, false, 'stale_gen_rebuild'), false);
    assert.equal(h.calls.l4, l4BeforeL3Fail);
    // Active generation L3 rebuild failure escalates to L4 terminal failure immediately
    assert.equal(h.exec.onTunnelRebuildOutcome(62, false, 'tun_create_failed'), true);
    assert.equal(h.calls.l4, l4BeforeL3Fail + 1);
    assert.equal(h.exec.getStats().episodeStage, 'TERMINAL_FAILURE');
  });
});

describe('Round 3 P0 Recovery Timing Edge Cases (Async L3, Evidence Binding, Awaiting-Verification Handoffs)', () => {
  function createTimingHarness(configOverrides = {}) {
    const { GradedRecoveryExecutor } = GradedRecoveryExecutorMod;
    let nowMs = 2_000_000;
    let nextId = 1;
    const timers = new Map();
    const order = [];
    const rebuildOpIds = [];

    const exec = new GradedRecoveryExecutor(
      {
        resetOutbound: () => {
          order.push(1);
          return true;
        },
        restartCore: () => {
          order.push(2);
          return true;
        },
        rebuildTunnel: (_reason, _gen, opId) => {
          order.push(3);
          rebuildOpIds.push(opId);
          return true;
        },
        onTerminalFailure: () => {
          order.push(4);
        }
      },
      {
        maxOutboundResets: 2,
        maxCoreRestarts: 2,
        maxTunRebuilds: 1,
        baseDelayMs: 1500,
        maxDelayMs: 60000,
        rateLimitWindowMs: 300000,
        maxExecutionsPerWindow: 20,
        minInterEpisodeCooldownMs: 3000,
        tunnelRebuildTimeoutMs: 45000,
        ...configOverrides
      },
      (cb, delayMs) => {
        const id = nextId++;
        timers.set(id, { cb, delayMs });
        return id;
      },
      (id) => {
        timers.delete(id);
      },
      () => nowMs
    );

    return {
      exec,
      order,
      rebuildOpIds,
      now: () => nowMs,
      advance: (ms) => {
        nowMs += ms;
      },
      pendingTimerCount: () => timers.size,
      flushNext: () => {
        const entry = timers.entries().next().value;
        if (!entry) return -1;
        const [id, item] = entry;
        timers.delete(id);
        nowMs += item.delayMs;
        item.cb();
        return item.delayMs;
      }
    };
  }

  it('Issue 1: keeps async L3 rebuild in RECOVERY_IN_FLIGHT across offline/online handoffs, ignores duplicate/wrong-opId/late callbacks, and enforces bounded timeout', () => {
    const h = createTimingHarness();
    h.exec.startSession(101, true, 1);

    for (let i = 0; i < 5; i++) {
      h.advance(5000);
      h.exec.reportFault(101, `r3:${i}`, 'TEST', 'still_down');
      assert.ok(h.flushNext() >= 0);
    }
    assert.deepEqual(h.order, [1, 1, 2, 2, 3]);
    assert.equal(h.exec.getStats().episodeStage, 'RECOVERY_IN_FLIGHT');
    const opId = h.rebuildOpIds[0];
    assert.ok(opId > 0);

    // Offline/online handoffs and concurrent fault during L3 rebuild MUST coalesce (NO premature L4!)
    h.exec.setNetworkAvailable(false);
    h.advance(1000);
    h.exec.setNetworkAvailable(true);
    h.exec.reportFault(101, 'r3:overlap', 'TEST', 'concurrent_during_l3');
    assert.equal(h.exec.getStats().episodeStage, 'RECOVERY_IN_FLIGHT');
    assert.deepEqual(h.order, [1, 1, 2, 2, 3]);

    // Wrong operationId / wrong generation callbacks MUST be ignored
    assert.equal(h.exec.onTunnelRebuildOutcome(101, true, 'wrong_op', opId + 99), false);
    assert.equal(h.exec.onTunnelRebuildOutcome(100, true, 'wrong_gen', opId), false);
    assert.equal(h.exec.getStats().episodeStage, 'RECOVERY_IN_FLIGHT');

    // Valid L3 completion transitions cleanly to AWAITING_VERIFICATION and cancels rebuild timeout
    h.advance(1000);
    assert.equal(h.exec.onTunnelRebuildOutcome(101, true, 'completed', opId), true);
    assert.equal(h.exec.getStats().episodeStage, 'AWAITING_VERIFICATION');
    assert.equal(h.pendingTimerCount(), 0);

    // Duplicate late L3 failure callback AFTER completion MUST be ignored
    assert.equal(h.exec.onTunnelRebuildOutcome(101, false, 'duplicate_late', opId), false);
    assert.equal(h.exec.getStats().episodeStage, 'AWAITING_VERIFICATION');

    // Fresh post-completion business confirmation closes episode cleanly to IDLE
    h.advance(100);
    assert.equal(h.exec.confirmBusinessRecovery({
      generation: 101,
      coreRunning: true,
      tunChannelAlive: true,
      networkAvailable: true,
      freshBidirectionalTraffic: true,
      verifiedEndToEnd: true,
      usedDirectFallback: false,
      verifiedAtMs: h.now(),
      episodeId: h.exec.getStats().episodeId,
      actionId: h.exec.getStats().lastCompletedActionId,
      coreSessionId: 1
    }), true);
    assert.equal(h.exec.getStats().episodeStage, 'IDLE');

    // Separate session verifying bounded L3 timeout -> L4 + late callback ignored
    const h2 = createTimingHarness({ tunnelRebuildTimeoutMs: 30000 });
    h2.exec.startSession(102, true, 2);
    h2.exec.reportFault(102, 'l3to:1', 'ERR_TUN_LOST', 'tun_lost', 'LEVEL_3_TUN_REBUILD');
    assert.ok(h2.flushNext() >= 0); // executes L3 -> arms 30000ms timeout
    assert.equal(h2.exec.getStats().episodeStage, 'RECOVERY_IN_FLIGHT');
    assert.equal(h2.flushNext(), 30000); // L3 timeout fires -> L4!
    assert.equal(h2.exec.getStats().episodeStage, 'TERMINAL_FAILURE');
    assert.deepEqual(h2.order, [3, 4]);
    assert.equal(h2.exec.onTunnelRebuildOutcome(102, true, 'too_late', h2.rebuildOpIds[0]), false);
    assert.equal(h2.exec.getStats().episodeStage, 'TERMINAL_FAILURE');

    // Manual stop & auth revocation during in-flight L3 ignore subsequent callback
    const h3 = createTimingHarness();
    h3.exec.startSession(103, true, 3);
    h3.exec.reportFault(103, 'l3stop:1', 'ERR_TUN_LOST', 'tun_lost', 'LEVEL_3_TUN_REBUILD');
    assert.ok(h3.flushNext() >= 0);
    h3.exec.onUserManualStop();
    assert.equal(h3.pendingTimerCount(), 0);
    assert.equal(h3.exec.onTunnelRebuildOutcome(103, true, 'after_stop', h3.rebuildOpIds[0]), false);
    assert.equal(h3.exec.getStats().episodeStage, 'IDLE');
  });

  it('Issue 2: rejects pre-fault, pre-recovery, replayed, offline, missing-timestamp, and mismatched episode/action/coreSession confirmations', () => {
    const h = createTimingHarness();
    h.exec.startSession(201, true, 10);

    const preFaultTs = h.now() - 5000;
    h.exec.reportFault(201, 'ep1', 'TEST', 'fault1');
    assert.ok(h.flushNext() >= 0); // L1 completes
    const ep1Stats = h.exec.getStats();
    h.advance(100);

    // 1. Pre-fault timestamp rejected
    assert.equal(h.exec.confirmBusinessRecovery({
      generation: 201, coreRunning: true, tunChannelAlive: true, networkAvailable: true,
      freshBidirectionalTraffic: true, verifiedEndToEnd: true, usedDirectFallback: false,
      verifiedAtMs: preFaultTs
    }), false);

    // 2. Missing timestamp rejected
    assert.equal(h.exec.confirmBusinessRecovery({
      generation: 201, coreRunning: true, tunChannelAlive: true, networkAvailable: true,
      freshBidirectionalTraffic: true, verifiedEndToEnd: true, usedDirectFallback: false
    }), false);

    // 3. Mismatched episodeId / actionId / coreSessionId rejected
    assert.equal(h.exec.confirmBusinessRecovery({
      generation: 201, coreRunning: true, tunChannelAlive: true, networkAvailable: true,
      freshBidirectionalTraffic: true, verifiedEndToEnd: true, usedDirectFallback: false,
      verifiedAtMs: h.now(), episodeId: ep1Stats.episodeId + 1
    }), false);
    assert.equal(h.exec.confirmBusinessRecovery({
      generation: 201, coreRunning: true, tunChannelAlive: true, networkAvailable: true,
      freshBidirectionalTraffic: true, verifiedEndToEnd: true, usedDirectFallback: false,
      verifiedAtMs: h.now(), actionId: ep1Stats.lastCompletedActionId + 1
    }), false);
    assert.equal(h.exec.confirmBusinessRecovery({
      generation: 201, coreRunning: true, tunChannelAlive: true, networkAvailable: true,
      freshBidirectionalTraffic: true, verifiedEndToEnd: true, usedDirectFallback: false,
      verifiedAtMs: h.now(), coreSessionId: 9
    }), false);

    // 4. Delayed confirmation arriving while executor is offline rejected even if caller sets networkAvailable=true
    const onlineStamp = h.now();
    h.exec.setNetworkAvailable(false);
    h.advance(250);
    assert.equal(h.exec.confirmBusinessRecovery({
      generation: 201, coreRunning: true, tunChannelAlive: true, networkAvailable: true,
      freshBidirectionalTraffic: true, verifiedEndToEnd: true, usedDirectFallback: false,
      verifiedAtMs: onlineStamp
    }), false);
    assert.equal(h.exec.getStats().episodeStage, 'AWAITING_VERIFICATION');

    // Back online -> fresh confirmation accepted
    h.exec.setNetworkAvailable(true);
    h.advance(100);
    const ep1ConfirmTs = h.now();
    assert.equal(h.exec.confirmBusinessRecovery({
      generation: 201, coreRunning: true, tunChannelAlive: true, networkAvailable: true,
      freshBidirectionalTraffic: true, verifiedEndToEnd: true, usedDirectFallback: false,
      verifiedAtMs: ep1ConfirmTs, episodeId: ep1Stats.episodeId, actionId: ep1Stats.lastCompletedActionId, coreSessionId: 10
    }), true);
    assert.equal(h.exec.getStats().episodeStage, 'IDLE');

    // 5. New episode 2: re-submitting ep1ConfirmTs MUST be rejected
    h.advance(65000);
    h.exec.reportFault(201, 'ep2', 'TEST', 'fault2');
    assert.ok(h.flushNext() >= 0);
    h.advance(100);
    assert.equal(h.exec.confirmBusinessRecovery({
      generation: 201, coreRunning: true, tunChannelAlive: true, networkAvailable: true,
      freshBidirectionalTraffic: true, verifiedEndToEnd: true, usedDirectFallback: false,
      verifiedAtMs: ep1ConfirmTs
    }), false);
    assert.equal(h.exec.getStats().episodeStage, 'AWAITING_VERIFICATION');
    assert.ok(h.exec.getStats().rejectedConfirmCount >= 7);
  });

  it('Issue 3: repeated offline/online handoffs during AWAITING_VERIFICATION never drain L1->L2->L3->L4 budget without new fault evidence', () => {
    const h = createTimingHarness();
    h.exec.startSession(301, true, 1);

    h.exec.reportFault(301, 'only_fault', 'TEST', 'transient');
    assert.ok(h.flushNext() >= 0);
    assert.deepEqual(h.order, [1]);
    assert.equal(h.exec.getStats().episodeStage, 'AWAITING_VERIFICATION');

    // 10 consecutive offline/online handoffs with NO new fault evidence MUST NOT schedule L1/L2/L3/L4!
    for (let i = 0; i < 10; i++) {
      h.advance(10000);
      h.exec.setNetworkAvailable(false);
      assert.equal(h.exec.getStats().episodeStage, 'AWAITING_VERIFICATION');
      h.advance(10000);
      const out = h.exec.setNetworkAvailable(true);
      assert.equal(out.scheduled, false);
      assert.equal(h.flushNext(), -1);
      assert.equal(h.exec.getStats().episodeStage, 'AWAITING_VERIFICATION');
    }
    assert.deepEqual(h.order, [1]);

    // If a REAL second fault is subsequently reported, bounded escalation still progresses cleanly:
    // L1 (2nd) -> L2 -> L2 -> L3 -> L4!
    const remaining = [1, 2, 2, 3, 4];
    for (let i = 0; i < remaining.length; i++) {
      h.advance(5000);
      h.exec.reportFault(301, `real_still_down:${i}`, 'TEST', 'persistent');
      h.flushNext();
      if (h.order.at(-1) === 3) {
        h.advance(500);
        assert.equal(h.exec.onTunnelRebuildOutcome(301, true, 'completed'), true);
      }
    }
    assert.deepEqual(h.order, [1, 1, 2, 2, 3, 4]);
    assert.equal(h.exec.getStats().episodeStage, 'TERMINAL_FAILURE');
  });
});

describe('P1 Background Keepalive & Low-Power Optimization Regressions', () => {
  it('filters sub-2KiB protocol keepalive trickles (Round 3 52B/156B TCP ACKs) so screen-off drops cleanly into SCREEN_OFF_IDLE', () => {
    const { PowerPolicyEngine } = PowerPolicyEngineMod;

    // 1. User browses until t=100000, locks screen at t=105000 -> enters SCREEN_OFF_ACTIVE_TRAFFIC, step 0->1
    const atLock = PowerPolicyEngine.evaluateTrafficActivity(
      500000, 300000, 500000, 300000, 100000, 105000, false, true, 0
    );
    assert.equal(atLock.hasActiveTraffic, true);
    assert.equal(atLock.shouldScheduleIdleCooldown, true);
    assert.equal(atLock.idleCooldownDelayMs, 15500);
    assert.equal(atLock.nextCooldownStep, 1);

    // 2. Cooldown fires at t=120500; during the 15.5s window only 3x52B TCP keepalive ACKs (+156B tx, +312B rx = 468B < 2048B) moved!
    //    Trickle MUST be ignored so the core drops to SCREEN_OFF_IDLE instead of looping forever in SCREEN_OFF_ACTIVE_TRAFFIC.
    const afterTrickle = PowerPolicyEngine.evaluateTrafficActivity(
      500312, 300156, 500000, 300000, atLock.nextLastTrafficActiveAtMs, 120500, false, true, atLock.nextCooldownStep
    );
    assert.equal(afterTrickle.trickleIgnored, true);
    assert.equal(afterTrickle.bytesMoved, false);
    assert.equal(afterTrickle.hasActiveTraffic, false);
    assert.equal(afterTrickle.shouldScheduleIdleCooldown, false);
    assert.equal(afterTrickle.nextCooldownStep, 0);

    const idleDecision = PowerPolicyEngine.evaluate({
      isUiVisible: false, isScreenActive: false, systemPowerMode: 600, thermalLevel: 0,
      hasActiveTraffic: afterTrickle.hasActiveTraffic, isPhysicalNetworkAvailable: true,
      userBaseMemLimitMb: 40, allowFreeOsMemoryOnDrop: true
    });
    assert.equal(idleDecision.scenario, 'SCREEN_OFF_IDLE');
    assert.equal(idleDecision.corePowerMode, 'screen_off');
    assert.equal(idleDecision.logFlushIntervalMs, 60000);
    assert.equal(idleDecision.uiRefreshIntervalMs, 0);
    assert.equal(idleDecision.metricsSyncIntervalMs, 0);
  });

  it('bounds screen-off cooldown to exponential steps (20.5s -> 60s -> 180s) and stops periodic wakeups during continuous background transfers', () => {
    const { PowerPolicyEngine } = PowerPolicyEngineMod;

    // Simulate continuous audio stream / download with screen off (> 8 KiB each check)
    let rx = 1_000_000;
    let tx = 200_000;
    let lastActive = 500_000;
    let now = 500_000;
    let step = 0;

    // Step 0 -> 1 (~20.5s)
    const s0 = PowerPolicyEngine.evaluateTrafficActivity(rx + 8192, tx + 1024, rx, tx, lastActive, now, false, true, step);
    assert.equal(s0.hasActiveTraffic, true);
    assert.equal(s0.trickleIgnored, false);
    assert.equal(s0.shouldScheduleIdleCooldown, true);
    assert.equal(s0.idleCooldownDelayMs, 20500);
    assert.equal(s0.nextCooldownStep, 1);

    // Step 1 -> 2 (60s)
    rx += 8192; tx += 1024; lastActive = s0.nextLastTrafficActiveAtMs; now += s0.idleCooldownDelayMs; step = s0.nextCooldownStep;
    const s1 = PowerPolicyEngine.evaluateTrafficActivity(rx + 16384, tx + 2048, rx, tx, lastActive, now, false, true, step);
    assert.equal(s1.hasActiveTraffic, true);
    assert.equal(s1.shouldScheduleIdleCooldown, true);
    assert.equal(s1.idleCooldownDelayMs, 60000);
    assert.equal(s1.nextCooldownStep, 2);

    // Step 2 -> 3 (180s)
    rx += 16384; tx += 2048; lastActive = s1.nextLastTrafficActiveAtMs; now += s1.idleCooldownDelayMs; step = s1.nextCooldownStep;
    const s2 = PowerPolicyEngine.evaluateTrafficActivity(rx + 32768, tx + 4096, rx, tx, lastActive, now, false, true, step);
    assert.equal(s2.hasActiveTraffic, true);
    assert.equal(s2.shouldScheduleIdleCooldown, true);
    assert.equal(s2.idleCooldownDelayMs, 180000);
    assert.equal(s2.nextCooldownStep, 3);

    // Step 3 -> settles at sparse 5-minute quiescence ceiling (300000ms) while active transfer runs,
    // avoiding high-frequency wakeups while still catching eventual traffic stop!
    rx += 32768; tx += 4096; lastActive = s2.nextLastTrafficActiveAtMs; now += s2.idleCooldownDelayMs; step = s2.nextCooldownStep;
    const s3 = PowerPolicyEngine.evaluateTrafficActivity(rx + 32768, tx + 4096, rx, tx, lastActive, now, false, true, step);
    assert.equal(s3.hasActiveTraffic, true);
    assert.equal(s3.shouldScheduleIdleCooldown, true);
    assert.equal(s3.idleCooldownDelayMs, 300000);
    assert.equal(s3.nextCooldownStep, 3);

    // Scenario 3 emits screen_off_active command so Go core also runs event-driven quiescence downshift
    const activeDecision = PowerPolicyEngine.evaluate({
      isUiVisible: false, isScreenActive: false, systemPowerMode: 600, thermalLevel: 0,
      hasActiveTraffic: true, isPhysicalNetworkAvailable: true,
      userBaseMemLimitMb: 40, allowFreeOsMemoryOnDrop: true
    });
    assert.equal(activeDecision.scenario, 'SCREEN_OFF_ACTIVE_TRAFFIC');
    assert.equal(activeDecision.corePowerMode, 'power_save');
    assert.equal(activeDecision.coreCommandMode, 'screen_off_active');

    // Sustained transfer finishes -> sparse ceiling fires with 0 significant bytes -> drops to SCREEN_OFF_IDLE with 0 timers!
    rx += 32768; tx += 4096; lastActive = s3.nextLastTrafficActiveAtMs; now += s3.idleCooldownDelayMs; step = s3.nextCooldownStep;
    const sStop = PowerPolicyEngine.evaluateTrafficActivity(rx + 156, tx + 52, rx, tx, lastActive, now, false, true, step);
    assert.equal(sStop.hasActiveTraffic, false);
    assert.equal(sStop.trickleIgnored, true);
    assert.equal(sStop.shouldScheduleIdleCooldown, false);
    assert.equal(sStop.idleCooldownDelayMs, 0);
    assert.equal(sStop.nextCooldownStep, 0);

    // Screen turns back ON -> cooldown step resets to 0 immediately
    const wake = PowerPolicyEngine.evaluateTrafficActivity(rx + 156, tx + 52, rx + 156, tx + 52, s3.nextLastTrafficActiveAtMs, now + 5000, true, true, s3.nextCooldownStep);
    assert.equal(wake.nextCooldownStep, 0);
    assert.equal(wake.shouldScheduleIdleCooldown, false);
  });
});

describe('Round 4 Boundary & Offline-Simulation Regressions', () => {
  it('L3 rebuild destroy() or create() delayed past 45,001ms after L4 timeout NEVER starts core or writes ACTIVE, and cleans ONLY its own temp handle', async () => {
    const { GradedRecoveryExecutor } = GradedRecoveryExecutorMod;
    const { TunnelRebuildGuard } = TunnelRebuildGuardMod;

    // Case A: destroyOldConnection() hangs past 45,001ms L4 timeout
    {
      let nowMs = 3_000_000;
      let nextId = 1;
      const timers = new Map();
      const l4Calls = [];
      let capturedOpId = 0;

      const exec = new GradedRecoveryExecutor(
        {
          resetOutbound: () => true,
          restartCore: () => true,
          rebuildTunnel: (_reason, _gen, opId) => {
            capturedOpId = opId;
            return true;
          },
          onTerminalFailure: (code, reason) => l4Calls.push({ code, reason })
        },
        {
          maxOutboundResets: 2,
          maxCoreRestarts: 2,
          maxTunRebuilds: 1,
          baseDelayMs: 1000,
          maxDelayMs: 60000,
          rateLimitWindowMs: 300000,
          maxExecutionsPerWindow: 20,
          minInterEpisodeCooldownMs: 1000,
          tunnelRebuildTimeoutMs: 45000
        },
        (cb, delayMs) => {
          const id = nextId++;
          timers.set(id, { cb, delayMs });
          return id;
        },
        (id) => timers.delete(id),
        () => nowMs
      );
      const flushNext = () => {
        const entry = timers.entries().next().value;
        if (!entry) return -1;
        const [id, item] = entry;
        timers.delete(id);
        nowMs += item.delayMs;
        item.cb();
        return item.delayMs;
      };

      exec.startSession(77, true, 1, 1);
      exec.reportFault(77, 'l3_hang_destroy', 'ERR_TUN_LOST', 'tun_lost', 'LEVEL_3_TUN_REBUILD');
      assert.ok(flushNext() >= 0);
      assert.equal(exec.getStats().episodeStage, 'RECOVERY_IN_FLIGHT');
      assert.equal(exec.isTunnelRebuildOperationActive(77, capturedOpId), true);

      let resolveDestroy;
      let tempCreated = 0;
      let startedCore = 0;
      let wroteActive = 0;
      const destroyedTemp = [];

      const rebuildPromise = TunnelRebuildGuard.runGuardedRebuild(77, capturedOpId, {
        isOperationActive: (g, op) => exec.isTunnelRebuildOperationActive(g, op),
        stopCore: () => {},
        destroyOldConnection: () => new Promise((resolve) => { resolveDestroy = resolve; }),
        createTemporaryHandle: () => {
          tempCreated += 1;
          return { id: 'temp-handle-a' };
        },
        protectHandle: async () => {},
        createTunnelFd: async () => 99,
        destroyTemporaryHandle: async (h) => { destroyedTemp.push(h.id); },
        startCoreAndActivate: () => {
          startedCore += 1;
          wroteActive += 1;
          return true;
        }
      });

      // Fire 45,000ms timeout + 1ms -> L4 TERMINAL_FAILURE fires BEFORE destroyOldConnection resolves!
      assert.equal(flushNext(), 45000);
      nowMs += 1;
      assert.equal(exec.getStats().episodeStage, 'TERMINAL_FAILURE');
      assert.equal(l4Calls.length, 1);
      assert.equal(exec.isTunnelRebuildOperationActive(77, capturedOpId), false);

      // Late destroyOldConnection resolves at 45,001ms
      resolveDestroy();
      const resultA = await rebuildPromise;
      assert.equal(resultA.expired, true);
      assert.equal(resultA.expiredStage, 'after_destroy_old');
      assert.equal(resultA.startedCore, false);
      assert.equal(tempCreated, 0);
      assert.equal(startedCore, 0);
      assert.equal(wroteActive, 0);
      assert.deepEqual(destroyedTemp, []);
      assert.equal(exec.getStats().episodeStage, 'TERMINAL_FAILURE');
    }

    // Case B: createTunnelFd() hangs past 45,001ms L4 timeout -> cleans ONLY its own temp handle, NEVER starts core/writes ACTIVE
    {
      let nowMs = 4_000_000;
      let nextId = 1;
      const timers = new Map();
      let capturedOpId = 0;

      const exec = new GradedRecoveryExecutor(
        {
          resetOutbound: () => true,
          restartCore: () => true,
          rebuildTunnel: (_reason, _gen, opId) => {
            capturedOpId = opId;
            return true;
          },
          onTerminalFailure: () => {}
        },
        {
          maxOutboundResets: 2,
          maxCoreRestarts: 2,
          maxTunRebuilds: 1,
          baseDelayMs: 1000,
          maxDelayMs: 60000,
          rateLimitWindowMs: 300000,
          maxExecutionsPerWindow: 20,
          minInterEpisodeCooldownMs: 1000,
          tunnelRebuildTimeoutMs: 45000
        },
        (cb, delayMs) => {
          const id = nextId++;
          timers.set(id, { cb, delayMs });
          return id;
        },
        (id) => timers.delete(id),
        () => nowMs
      );
      const flushNext = () => {
        const entry = timers.entries().next().value;
        if (!entry) return -1;
        const [id, item] = entry;
        timers.delete(id);
        nowMs += item.delayMs;
        item.cb();
        return item.delayMs;
      };

      exec.startSession(88, true, 2, 1);
      exec.reportFault(88, 'l3_hang_create', 'ERR_TUN_LOST', 'tun_lost', 'LEVEL_3_TUN_REBUILD');
      assert.ok(flushNext() >= 0);

      let resolveCreate;
      let startedCore = 0;
      const destroyedTemp = [];
      let liveSessionHandleTouched = false;

      const rebuildPromise = TunnelRebuildGuard.runGuardedRebuild(88, capturedOpId, {
        isOperationActive: (g, op) => exec.isTunnelRebuildOperationActive(g, op),
        stopCore: () => {},
        destroyOldConnection: async () => {},
        createTemporaryHandle: () => ({ id: 'temp-handle-b' }),
        protectHandle: async () => {},
        createTunnelFd: () => new Promise((resolve) => { resolveCreate = resolve; }),
        destroyTemporaryHandle: async (h, fd, stage) => {
          destroyedTemp.push({ id: h.id, fd, stage });
        },
        startCoreAndActivate: () => {
          startedCore += 1;
          liveSessionHandleTouched = true;
          return true;
        }
      });

      // Wait a microtask so createTunnelFd is awaiting
      await Promise.resolve();
      await Promise.resolve();
      await Promise.resolve();

      // Timeout fires at 45,000ms -> L4 TERMINAL_FAILURE
      assert.equal(flushNext(), 45000);
      nowMs += 1;
      assert.equal(exec.getStats().episodeStage, 'TERMINAL_FAILURE');

      // Late createTunnelFd resolves at 45,001ms with fd=123
      resolveCreate(123);
      const resultB = await rebuildPromise;
      assert.equal(resultB.expired, true);
      assert.equal(resultB.expiredStage, 'after_create_tun');
      assert.equal(resultB.cleanedTempHandle, true);
      assert.equal(resultB.startedCore, false);
      assert.equal(startedCore, 0);
      assert.equal(liveSessionHandleTouched, false);
      assert.deepEqual(destroyedTemp, [{ id: 'temp-handle-b', fd: 123, stage: 'after_create_tun' }]);
      assert.equal(exec.getStats().episodeStage, 'TERMINAL_FAILURE');
    }
  });

  it('L4 terminal error (-2005 / TERMINAL_FAILURE) is classified non-recoverable so online UI NEVER launches a whole-session retry', () => {
    const { ConnectionDiagnostics } = ConnectionDiagnosticsMod;
    const { ReconnectPolicy } = ReconnectPolicyMod;

    assert.equal(ConnectionDiagnostics.isNonRecoverableTerminalError(-2005, 'VPN_-2005', -2005, 'TERMINAL_FAILURE'), true);
    assert.equal(ConnectionDiagnostics.isNonRecoverableTerminalError(0, 'ERR_RECOVERY_TERMINAL_L4', -2005, 'TERMINAL_FAILURE'), true);
    assert.equal(ConnectionDiagnostics.isNonRecoverableTerminalError(-2005, 'ERR_TUN_REBUILD_TIMEOUT', -2005, 'TERMINAL_FAILURE'), true);
    assert.equal(ConnectionDiagnostics.isNonRecoverableTerminalError(0, 'ERR_RECOVERY_RATE_LIMITED', 0, 'TERMINAL_FAILURE'), true);
    assert.equal(ConnectionDiagnostics.isNonRecoverableTerminalError(0, 'SOCKET_RESET', 0, 'AWAITING_VERIFICATION'), false);

    // Online UI ReconnectPolicy receives L4 -2005 as non-recoverable -> halts retries and clears userDesiresConnected
    const policy = new ReconnectPolicy(5, 1500, 60000);
    policy.onUserStartRequested();
    policy.onNetworkAvailable('WIFI', 100);
    const nonRec = ConnectionDiagnostics.isNonRecoverableTerminalError(-2005, 'ERR_TUN_REBUILD_TIMEOUT', -2005, 'TERMINAL_FAILURE');
    const dir = policy.onCoreError('ERR_TUN_REBUILD_TIMEOUT', !nonRec);
    assert.equal(dir.action, 'FAIL_EXHAUSTED');
    assert.equal(policy.isUserDesiringConnected(), false);

    // Subsequent network availability while online MUST NOT relaunch whole-session retry!
    const afterNet = policy.onNetworkAvailable('CELLULAR', 101);
    assert.equal(afterNet.action, 'NONE');
  });

  it('external verification binds post-recovery baseline timestamp, physical networkEpoch, and extensionGeneration to block pre-L1 traffic and generation drift', () => {
    const { ConnectionDiagnostics } = ConnectionDiagnosticsMod;
    const { GradedRecoveryExecutor } = GradedRecoveryExecutorMod;
    const { NetworkEventCoalescer } = NetworkEventCoalescerMod;

    // 1. NetworkEventCoalescer increments physical networkEpoch on real switches and keeps it stable on duplicates
    const coal = new NetworkEventCoalescer();
    const d1 = coal.evaluate('netAvailable', 100, ['WIFI'], 'dns1', 'wlan0', 'r1', true);
    const d1Dup = coal.evaluate('netCapabilitiesChange', 100, ['WIFI'], 'dns1', 'wlan0', 'r1', true);
    assert.equal(d1Dup.networkEpoch, d1.networkEpoch);
    const d2 = coal.evaluate('netAvailable', 200, ['CELLULAR'], 'dns2', 'rmnet0', 'r2', true);
    assert.ok(d2.networkEpoch > d1.networkEpoch);

    // 2. Baseline captured BEFORE L1 recovery completed MUST be rejected by evaluateExternalAppVerification!
    const preL1Baseline = {
      generation: 1,
      extensionGeneration: 32,
      coreSessionId: 5,
      networkEpoch: d1.networkEpoch,
      recoveryActionId: 0,
      recoveryCompletedAtMs: 0,
      beforeRxBytes: 10000,
      beforeTxBytes: 5000,
      capturedAtMs: 100000
    };
    const rejectedPreL1 = ConnectionDiagnostics.evaluateExternalAppVerification(
      preL1Baseline, 1, 5, true, true, true, 50000, 20000, true, 120, 'pre-L1 traffic', 105000,
      32, d1.networkEpoch, 1, 102000 // recovery completed AFTER baseline capturedAtMs=100000!
    );
    assert.equal(rejectedPreL1.status, 'CHANNEL_BYPASSED');
    assert.equal(rejectedPreL1.corroboratedByTunDelta, false);

    // 3. Baseline from an older physical networkEpoch MUST be rejected!
    const postL1OldEpoch = {
      generation: 1,
      extensionGeneration: 32,
      coreSessionId: 5,
      networkEpoch: d1.networkEpoch,
      recoveryActionId: 1,
      recoveryCompletedAtMs: 102000,
      beforeRxBytes: 50000,
      beforeTxBytes: 20000,
      capturedAtMs: 103000
    };
    const rejectedStaleEpoch = ConnectionDiagnostics.evaluateExternalAppVerification(
      postL1OldEpoch, 1, 5, true, true, true, 70000, 30000, true, 90, 'stale net epoch', 108000,
      32, d2.networkEpoch, 1, 102000
    );
    assert.equal(rejectedStaleEpoch.status, 'CHANNEL_BYPASSED');

    // 4. UI-vs-Extension generation mismatch (baseExtGen=32 != curExtGen=33) MUST be rejected!
    const rejectedExtGenDrift = ConnectionDiagnostics.evaluateExternalAppVerification(
      postL1OldEpoch, 1, 5, true, true, true, 70000, 30000, true, 90, 'ext gen drift', 108000,
      33, d1.networkEpoch, 1, 102000
    );
    assert.equal(rejectedExtGenDrift.status, 'CHANNEL_BYPASSED');

    // 5. Fresh post-recovery baseline with matching extGen + networkEpoch + positive bidirectional TUN delta succeeds!
    const freshPostL1 = {
      generation: 1,
      extensionGeneration: 32,
      coreSessionId: 5,
      networkEpoch: d2.networkEpoch,
      recoveryActionId: 1,
      recoveryCompletedAtMs: 102000,
      beforeRxBytes: 50000,
      beforeTxBytes: 20000,
      capturedAtMs: 103000
    };
    const accepted = ConnectionDiagnostics.evaluateExternalAppVerification(
      freshPostL1, 1, 5, true, true, true, 64000, 24000, true, 85, 'fresh post-L1 browser request', 104500,
      32, d2.networkEpoch, 1, 102000
    );
    assert.equal(accepted.status, 'VERIFIED_EXPECTED_CHANNEL');
    assert.equal(accepted.corroboratedByTunDelta, true);

    // 6. GradedRecoveryExecutor.confirmBusinessRecovery ALSO enforces baselineCapturedAtMs & networkEpoch!
    let nowMs = 5_000_000;
    let nextId = 1;
    const timers = new Map();
    const exec = new GradedRecoveryExecutor(
      {
        resetOutbound: () => true,
        restartCore: () => true,
        rebuildTunnel: () => true,
        onTerminalFailure: () => {}
      },
      undefined,
      (cb, delayMs) => {
        const id = nextId++;
        timers.set(id, { cb, delayMs });
        return id;
      },
      (id) => timers.delete(id),
      () => nowMs
    );
    exec.startSession(32, true, 5, 10);
    const preFaultBaselineTs = nowMs;
    nowMs += 1000;
    exec.reportFault(32, 'r4_ep1', 'SOCKET_RESET', 'transient');
    const [tid, item] = timers.entries().next().value;
    timers.delete(tid);
    nowMs += item.delayMs;
    item.cb(); // L1 completes at nowMs
    const recCompletedMs = exec.getStats().lastRecoveryCompletedAtMs;
    nowMs += 500;

    // Pre-L1 baselineCapturedAtMs rejected
    assert.equal(exec.confirmBusinessRecovery({
      generation: 32,
      coreRunning: true,
      tunChannelAlive: true,
      networkAvailable: true,
      freshBidirectionalTraffic: true,
      verifiedEndToEnd: true,
      usedDirectFallback: false,
      verifiedAtMs: nowMs,
      baselineCapturedAtMs: preFaultBaselineTs,
      networkEpoch: 10,
      coreSessionId: 5
    }), false);

    // Stale physical networkEpoch rejected after physical network switched to epoch 11 -> 12
    exec.setNetworkAvailable(false, 11);
    exec.setNetworkAvailable(true, 12);
    const restoredAtMs = nowMs;
    nowMs += 200;
    assert.equal(exec.confirmBusinessRecovery({
      generation: 32,
      coreRunning: true,
      tunChannelAlive: true,
      networkAvailable: true,
      freshBidirectionalTraffic: true,
      verifiedEndToEnd: true,
      usedDirectFallback: false,
      verifiedAtMs: nowMs,
      baselineCapturedAtMs: recCompletedMs + 10,
      networkEpoch: 10, // old epoch before switch!
      coreSessionId: 5
    }), false);

    // Pre-handoff baseline (captured before network restored to epoch 12) is ALSO rejected!
    assert.equal(exec.confirmBusinessRecovery({
      generation: 32,
      coreRunning: true,
      tunChannelAlive: true,
      networkAvailable: true,
      freshBidirectionalTraffic: true,
      verifiedEndToEnd: true,
      usedDirectFallback: false,
      verifiedAtMs: nowMs,
      baselineCapturedAtMs: recCompletedMs + 10, // before restoredAtMs!
      networkEpoch: 12,
      coreSessionId: 5
    }), false);

    // Fresh post-restoration baseline on current networkEpoch=12 succeeds!
    assert.equal(exec.confirmBusinessRecovery({
      generation: 32,
      coreRunning: true,
      tunChannelAlive: true,
      networkAvailable: true,
      freshBidirectionalTraffic: true,
      verifiedEndToEnd: true,
      usedDirectFallback: false,
      verifiedAtMs: nowMs,
      baselineCapturedAtMs: restoredAtMs + 50,
      networkEpoch: 12,
      coreSessionId: 5
    }), true);
    assert.equal(exec.getStats().episodeStage, 'IDLE');
  });
});







