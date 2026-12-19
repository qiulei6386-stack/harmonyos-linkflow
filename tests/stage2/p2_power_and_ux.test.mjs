import test, { describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { stripTypeScriptTypes } from 'node:module';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

let tmpDir = '';
let PowerPolicyEngineMod;
let TelemetryMetricsMod;
let AppSettingsStoreMod;
let FileStorageBackendMod;
let ProfileImportParserMod;
let ThemeTokensMod;

function transpileRelFile(relPath, outRoot) {
  const srcPath = path.join(ETS_ROOT, relPath);
  const raw = fs.readFileSync(srcPath, 'utf8');
  let jsCode = stripTypeScriptTypes(raw, { mode: 'transform' });
  jsCode = jsCode.replace(/(from\s+['"])(\.[^'"]+)(['"])/g, (_m, p1, spec, p3) => {
    if (spec.endsWith('.mjs') || spec.endsWith('.js')) {
      return `${p1}${spec}${p3}`;
    }
    return `${p1}${spec}.mjs${p3}`;
  });
  const outPath = path.join(outRoot, relPath.replace(/\.ets$/, '.mjs'));
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, jsCode, 'utf8');
  return outPath;
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p2-power-ux-test-'));
  transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  transpileRelFile('common/VpnConfigRules.ets', tmpDir);
  transpileRelFile('common/SplitScopeFingerprint.ets', tmpDir);
  transpileRelFile('common/EventLogBuffer.ets', tmpDir);
  transpileRelFile('common/SystemDiagnosticsParser.ets', tmpDir);
  transpileRelFile('core/SmartRoutingRules.ets', tmpDir);
  transpileRelFile('core/ProfileConfigManager.ets', tmpDir);

  const storagePath = transpileRelFile('core/FileStorageBackend.ets', tmpDir);
  const powerPath = transpileRelFile('core/PowerPolicyEngine.ets', tmpDir);
  const telPath = transpileRelFile('core/TelemetryMetrics.ets', tmpDir);
  transpileRelFile('core/LocaleManager.ets', tmpDir);
  const settingsPath = transpileRelFile('core/AppSettingsStore.ets', tmpDir);
  transpileRelFile('core/AirportSubscriptionParser.ets', tmpDir);
  const parserPath = transpileRelFile('core/ProfileImportParser.ets', tmpDir);
  const themePath = transpileRelFile('ui/ThemeTokens.ets', tmpDir);

  FileStorageBackendMod = await import(pathToFileURL(storagePath).href);
  PowerPolicyEngineMod = await import(pathToFileURL(powerPath).href);
  TelemetryMetricsMod = await import(pathToFileURL(telPath).href);
  AppSettingsStoreMod = await import(pathToFileURL(settingsPath).href);
  ProfileImportParserMod = await import(pathToFileURL(parserPath).href);
  ThemeTokensMod = await import(pathToFileURL(themePath).href);
});

after(() => {
  if (tmpDir) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('P2: Screen-Off Edge Idle Transition & Zero Background Polling', () => {
  test('1. Round 5 regression: pre-lock historical byte delta (50,452 B) NEVER delays already-idle screen-off to 20.5s/80s', () => {
    const { PowerPolicyEngine } = PowerPolicyEngineMod;

    // Scenario A: Last traffic was >20s before user locks phone, even though prevObservedRx hadn't been synced since
    const nowLock = 1_000_000;
    const edgeIdle = PowerPolicyEngine.evaluateTrafficActivity(
      150_452, // curRx
      20_000,  // curTx
      100_000, // prevRx (stale pre-lock sample -> +50,452 B historical delta!)
      20_000,  // prevTx
      nowLock - 25_000, // last active 25s ago -> already idle before lock
      nowLock,
      false,   // isScreenActive = false (SCREEN_OFF)
      true,    // coreRunning
      0,
      2048,
      true     // isScreenOffTransitionEdge = true!
    );

    assert.equal(edgeIdle.edgeBaselineReset, true);
    assert.equal(edgeIdle.hasActiveTraffic, false);
    assert.equal(edgeIdle.shouldScheduleIdleCooldown, false);
    assert.equal(edgeIdle.idleCooldownDelayMs, 0);

    const decision = PowerPolicyEngine.evaluate({
      isUiVisible: false,
      isScreenActive: false,
      systemPowerMode: 600,
      thermalLevel: 0,
      hasActiveTraffic: edgeIdle.hasActiveTraffic,
      isPhysicalNetworkAvailable: true,
      userBaseMemLimitMb: 40,
      allowFreeOsMemoryOnDrop: true
    });
    assert.equal(decision.scenario, 'SCREEN_OFF_IDLE');
    assert.equal(decision.coreCommandMode, 'screen_off');
    assert.equal(decision.metricsSyncIntervalMs, 0);
    assert.equal(decision.uiRefreshIntervalMs, 0);
  });

  test('2. Recently-active lock arms short 8s pre-Doze edge check (NOT 20.5s), drops to SCREEN_OFF_IDLE at 8s when quiet, protects real sustained transfer', () => {
    const { PowerPolicyEngine } = PowerPolicyEngineMod;

    // User finished loading a webpage 5s before locking phone
    const tLock = 2_000_000;
    const edgeRecent = PowerPolicyEngine.evaluateTrafficActivity(
      250_000,
      40_000,
      200_000, // +50 KiB pre-lock delta MUST NOT refresh post-lock timer
      40_000,
      tLock - 5_000,
      tLock,
      false,
      true,
      0,
      2048,
      true // isScreenOffTransitionEdge
    );
    assert.equal(edgeRecent.edgeBaselineReset, true);
    assert.equal(edgeRecent.hasActiveTraffic, true);
    assert.equal(edgeRecent.shouldScheduleIdleCooldown, true);
    // Short 8s pre-Doze edge check fires BEFORE HarmonyOS ~60s background timer coalescing!
    assert.equal(edgeRecent.idleCooldownDelayMs, 8000);
    assert.equal(edgeRecent.nextCooldownStep, 0);

    // Case 2a: 8s later, only a tiny 156B TCP ACK trickle occurred (< 2048 B) -> expires cleanly on next window or immediately if >20s
    const tProbeIdle = tLock + 16_000; // >20s since tLock-5s
    const afterQuiet = PowerPolicyEngine.evaluateTrafficActivity(
      250_156,
      40_000,
      250_000,
      40_000,
      edgeRecent.nextLastTrafficActiveAtMs,
      tProbeIdle,
      false,
      true,
      edgeRecent.nextCooldownStep,
      2048,
      false
    );
    assert.equal(afterQuiet.trickleIgnored, true);
    assert.equal(afterQuiet.hasActiveTraffic, false);
    assert.equal(afterQuiet.shouldScheduleIdleCooldown, false);

    // Case 2b: 8s later, genuine background download moved +64 KiB -> stays SCREEN_OFF_ACTIVE_TRAFFIC and backs off
    const tProbeActive = tLock + 8_000;
    const afterDownload = PowerPolicyEngine.evaluateTrafficActivity(
      315_536,
      40_000,
      250_000,
      40_000,
      edgeRecent.nextLastTrafficActiveAtMs,
      tProbeActive,
      false,
      true,
      edgeRecent.nextCooldownStep,
      2048,
      false
    );
    assert.equal(afterDownload.hasActiveTraffic, true);
    assert.equal(afterDownload.shouldScheduleIdleCooldown, true);
    assert.equal(afterDownload.idleCooldownDelayMs, 20500);
    assert.equal(afterDownload.nextCooldownStep, 1);
  });
});

describe('P2: Continuous Connection Timer (Monotonic Across Network Switch & UI Reattach)', () => {
  test('3. Keeps continuousTunnelUptimeMs continuous across physical network switch & cold UI reattach; resets only on stop or core restart', () => {
    const { TelemetryMetrics } = TelemetryMetricsMod;
    const tel = new TelemetryMetrics();

    const t0 = 10_000_000;
    tel.recordConnected(t0, false);
    tel.updateCoreMetrics({
      sessionId: 101,
      running: true,
      uptimeMs: 120_000,
      startCount: 1,
      startFailureCount: 0,
      stopCount: 0,
      networkSwitches: 0,
      protectSuccess: 10,
      protectFailure: 0,
      heapAllocBytes: 1024,
      heapSysBytes: 2048,
      numGoroutine: 16,
      numGc: 2,
      memLimitMb: 40
    }, t0 + 120_000);

    // Simulate physical network handoff / reconnect WITHOUT Go core restarting (same sessionId=101)
    tel.recordConnected(t0 + 125_000, true);
    const snapAfterSwitch = tel.getSnapshot(t0 + 130_000);
    // postRecoveryUptimeMs is 5s, while continuousTunnelUptimeMs stays continuous at 130s (NOT reset to 5s!)
    assert.equal(snapAfterSwitch.postRecoveryUptimeMs, 5_000);
    assert.equal(snapAfterSwitch.continuousTunnelUptimeMs, 130_000);
    assert.equal(snapAfterSwitch.lastMetricsSampledAtMs, t0 + 120_000);

    // Simulate cold UI reattach (new TelemetryMetrics with no activeConnectedSinceMs, core running 1 hour)
    const reattachedTel = new TelemetryMetrics();
    reattachedTel.updateCoreMetrics({
      sessionId: 101,
      running: true,
      uptimeMs: 3_600_000,
      startCount: 1,
      startFailureCount: 0,
      stopCount: 0,
      networkSwitches: 1,
      protectSuccess: 20,
      protectFailure: 0,
      heapAllocBytes: 1024,
      heapSysBytes: 2048,
      numGoroutine: 16,
      numGc: 5,
      memLimitMb: 40
    }, t0 + 3_600_000);
    const snapReattached = reattachedTel.getSnapshot(t0 + 3_605_000);
    assert.equal(snapReattached.continuousTunnelUptimeMs, 3_605_000);

    // Simulate real Go core restart (sessionId changes 101 -> 102)
    reattachedTel.updateCoreMetrics({
      sessionId: 102,
      running: true,
      uptimeMs: 1_000,
      startCount: 2,
      startFailureCount: 0,
      stopCount: 1,
      networkSwitches: 2,
      protectSuccess: 2,
      protectFailure: 0,
      heapAllocBytes: 1024,
      heapSysBytes: 2048,
      numGoroutine: 16,
      numGc: 1,
      memLimitMb: 40
    }, t0 + 3_610_000);
    const snapRestarted = reattachedTel.getSnapshot(t0 + 3_612_000);
    assert.equal(snapRestarted.continuousTunnelUptimeMs, 3_000);

    // Real disconnect clears timer to 0
    reattachedTel.recordDisconnect('user_stop', t0 + 3_615_000, false);
    assert.equal(reattachedTel.getSnapshot(t0 + 3_616_000).activeSessionUptimeMs, 0);
  });
});

describe('P2: Preserved UX Items (White Strip Guard, Light Theme, Unified Auto-Import)', () => {
  test('4. Light/Dark theme persists in AppSettingsStore, exposes distinct palettes, and keeps white-strip safe-area + window color guards', () => {
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { AppSettingsStore } = AppSettingsStoreMod;
    const { ThemeColors } = ThemeTokensMod;

    const storage = new InMemoryStorageBackend();
    const store = new AppSettingsStore(storage);
    assert.equal(store.getSnapshot().themeMode, 'dark');

    store.setThemeMode('light');
    assert.equal(store.getSnapshot().themeMode, 'light');

    const reloaded = new AppSettingsStore(storage);
    assert.equal(reloaded.getSnapshot().themeMode, 'light');

    const darkPal = ThemeColors.getPalette('dark');
    const lightPal = ThemeColors.getPalette('light');
    assert.notEqual(darkPal.bgCanvas, lightPal.bgCanvas);
    assert.notEqual(darkPal.textPrimary, lightPal.textPrimary);
    assert.equal(darkPal.bgCanvas, '#0B1018');
    assert.equal(lightPal.bgCanvas, '#F4F7FB');

    // Static check: bottom white-strip fix exists in BOTH EntryAbility.ets and Index.ets
    const entrySrc = fs.readFileSync(path.join(ETS_ROOT, 'entryability', 'EntryAbility.ets'), 'utf8');
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    assert.ok(entrySrc.includes('setWindowBackgroundColor('), 'EntryAbility.ets must call setWindowBackgroundColor');
    assert.ok(indexSrc.includes('expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])'), 'Index.ets must expand bottom safe area');
  });

  test('5. Unified Auto-Import accurately classifies single URI, offline/Base64 body, and HTTPS URL without clipboard or network access', () => {
    const { ProfileImportParser } = ProfileImportParserMod;

    assert.equal(ProfileImportParser.detectAutoImportKind('   \n  '), 'empty');
    assert.equal(
      ProfileImportParser.detectAutoImportKind('vless://11111111-1111-4111-8111-111111111111@edge.example.invalid:443?security=reality#Node1'),
      'single_uri'
    );
    assert.equal(
      ProfileImportParser.detectAutoImportKind('trojan://pass@edge.example.invalid:443#Node2'),
      'single_uri'
    );
    assert.equal(
      ProfileImportParser.detectAutoImportKind('https://sub.example.invalid/feed?token=abc'),
      'https_subscription'
    );
    assert.equal(
      ProfileImportParser.detectAutoImportKind('vless://a@b:443#1\nvless://c@d:443#2'),
      'offline_body'
    );
    const b64Body = Buffer.from('vless://11111111-1111-4111-8111-111111111111@edge.example.invalid:443#N1\n').toString('base64');
    assert.equal(ProfileImportParser.detectAutoImportKind(b64Body), 'offline_body');
  });

  test('6. P2 Round 7 power/FD refinements: demand-driven foreground timer, single-scan wake metrics, sanitized regular-file FD sub-categories, and Round 8 unplugged runbook', () => {
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    assert.ok(indexSrc.includes('shouldRunForegroundDisplayTimer()'), 'Index.ets must gate foreground timer by active session + visible telemetry screen');
    assert.ok(indexSrc.includes('ensureForegroundDisplayTimerState()'), 'Index.ets must reconcile foreground timer state on tab/state transitions');

    const extSrc = fs.readFileSync(path.join(ETS_ROOT, 'vpn', 'LinkFlowVpnExtensionAbility.ets'), 'utf8');
    assert.ok(extSrc.includes('preSampledRaw?: CoreRuntimeMetricsSnapshot | null'), 'Extension must support reusing sampled metrics on wake');
    assert.ok(extSrc.includes('appliedPowerUpdate ? null : sampledRaw'), 'Extension must avoid redundant /proc scans when power mode did not change');

    const modelsSrc = fs.readFileSync(path.join(ETS_ROOT, 'common', 'ProbeModels.ets'), 'utf8');
    for (const field of ['regularAppSandbox?', 'regularSystem?', 'regularProcSys?', 'regularTmpMem?', 'regularOther?', 'maxIdleAgeMs?', 'idleOver5mActive?']) {
      assert.ok(modelsSrc.includes(field), `ProbeModels.ets missing sanitized field ${field}`);
    }

    const runbookSrc = fs.readFileSync(path.join(REPO_ROOT, 'docs', 'stage2-device-test-runbook.md'), 'utf8');
    assert.ok(runbookSrc.includes('第八轮真机验收方案'), 'Runbook must contain Round 8 acceptance plan');
    assert.ok(runbookSrc.includes('USB 供电数据严禁用来证明实际续航或省电改善'), 'Runbook must explicitly disqualify USB 80% battery readings');
    assert.ok(runbookSrc.includes('regularAppSandbox'), 'Runbook must specify regular-file FD sub-category tracking');
  });
});

