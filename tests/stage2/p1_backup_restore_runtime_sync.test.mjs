// Addendum Item 4 regression suite (unexecuted during static-review-only session):
// - Restored settings sync with active connection via unified applySettingsSnapshotToRuntime
//   (allowBackgroundRun, lowPowerModeEnabled, autoReconnectOnNetworkSwitch, allowFreeOsMemoryOnDrop,
//    themePreference, languagePreference, notifications, desktop widgets)
// - Non-immediate changes (MTU, split scope) prompt reconnect without auto-disconnecting or auto-confirming expanded scope
// - Failure / rollback path also resyncs theme, locale, controller runtime prefs, notifications, and desktop widgets.
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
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
let AppSettingsMod;
let BackupMod;
let LocaleMod;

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

function makeSettings(overrides = {}) {
  return {
    schemaVersion: 1,
    allowBackgroundRun: true,
    lowPowerModeEnabled: false,
    autoReconnectOnNetworkSwitch: true,
    allowFreeOsMemoryOnDrop: true,
    themePreference: 'dark',
    themeMode: 'dark',
    languagePreference: 'zh-Hans',
    mtu: 1400,
    updatedAtMs: 1700000000000,
    ...overrides
  };
}

function makeSplitSnapshot(overrides = {}) {
  return {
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
    manualPresetSelections: [],
    ...overrides
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-restore-sync-'));
  const files = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'common/VpnConfigRules.ets',
    'common/SplitScopeFingerprint.ets',
    'common/PresetCatalog.ets',
    'core/FileStorageBackend.ets',
    'core/LocaleManager.ets',
    'core/AppSettingsStore.ets',
    'core/HarmonyNativeAppProbeCatalog.ets',
    'core/AppSearchCatalogData.ets',
    'core/AppSearchEngine.ets',
    'core/SmartRoutingRules.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/ContainerHostPreset.ets',
    'core/PresetCardStatusFormatter.ets',
    'core/SplitServiceNodeRules.ets',
    'core/SplitTunnelStore.ets',
    'core/EncryptedBackupService.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  AppSettingsMod = await import(pathToFileURL(path.join(tmpDir, 'core/AppSettingsStore.mjs')).href);
  BackupMod = await import(pathToFileURL(path.join(tmpDir, 'core/EncryptedBackupService.mjs')).href);
  LocaleMod = await import(pathToFileURL(path.join(tmpDir, 'core/LocaleManager.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Addendum Item 4: Restored settings runtime synchronization and rollback resync', () => {
  it('plans immediate runtime preference sync vs reconnect-deferred MTU/scope notices without auto-confirming expanded scope', () => {
    const prior = makeSettings({ mtu: 1400, lowPowerModeEnabled: false });
    const next = makeSettings({ mtu: 1360, lowPowerModeEnabled: true, allowBackgroundRun: false });

    const planConnected = AppSettingsMod.AppSettingsStore.analyzeRestoreRuntimeSync(
      prior,
      next,
      true,
      true,
      true
    );
    assert.ok(planConnected.immediateSyncFields.includes('allowBackgroundRun'));
    assert.ok(planConnected.immediateSyncFields.includes('lowPowerModeEnabled'));
    assert.ok(planConnected.immediateSyncFields.includes('autoReconnectOnNetworkSwitch'));
    assert.ok(planConnected.immediateSyncFields.includes('themePreference'));
    assert.ok(planConnected.immediateSyncFields.includes('languagePreference'));
    assert.deepEqual(planConnected.deferredReconnectFields, ['mtu', 'split_scope']);
    assert.equal(planConnected.needsReconnectNotice, true);
    assert.equal(planConnected.requiresScopeConfirmationNotice, true);
    assert.ok(planConnected.reconnectNoticeZh.includes('未自动断开'));
    assert.ok(planConnected.reconnectNoticeZh.includes('不会自动确认扩大范围'));

    const planDisconnected = AppSettingsMod.AppSettingsStore.analyzeRestoreRuntimeSync(
      prior,
      next,
      false,
      false,
      false
    );
    assert.equal(planDisconnected.needsReconnectNotice, false);
    assert.equal(planDisconnected.reconnectNoticeZh, '');
  });

  it('applies all restored runtime preferences on success AND resyncs all runtime state on failure/rollback without auto-disconnecting', () => {
    const code = [
      'class IndexRestoreHarness {',
      extractMethods('pages/Index.ets', [
        'applySettingsSnapshotToRuntime',
        'handleConfirmEncryptedRestore'
      ]),
      '}',
      'IndexRestoreHarness'
    ].join('\n');
    const js = stripTypeScriptTypes(code, { mode: 'transform' });

    const themeCalls = [];
    const ctx = {
      ConnectionState: ProbeModels.ConnectionState,
      AppSettingsStore: AppSettingsMod.AppSettingsStore,
      EncryptedBackupService: BackupMod.EncryptedBackupService,
      EntryAbility: {
        applyThemePreference: (pref, sysDark) => themeCalls.push({ pref, sysDark })
      }
    };
    const IndexRestoreHarness = vm.runInNewContext(js, ctx);

    const backupSvc = new BackupMod.EncryptedBackupService(createNodeCryptoProvider());
    const passphrase = 'LinkFlow-Restore-Sync-Passphrase-2026!';

    const exportedSettings = makeSettings({
      allowBackgroundRun: false,
      lowPowerModeEnabled: true,
      autoReconnectOnNetworkSwitch: false,
      allowFreeOsMemoryOnDrop: false,
      themePreference: 'light',
      themeMode: 'light',
      languagePreference: 'en',
      mtu: 1360
    });
    const exportedSplit = makeSplitSnapshot({
      selectedBundles: ['com.huawei.hmos.browser', 'com.droi.tong'],
      confirmedScopeFingerprint: 'old-device-fp-must-strip'
    });
    const exp = backupSvc.exportEncryptedBackup(passphrase, exportedSettings, exportedSplit, [], 1700000001000);
    assert.equal(exp.ok, true);

    function createHarnessInstance(failSplitWrite = false) {
      let currentSettings = makeSettings({
        allowBackgroundRun: true,
        lowPowerModeEnabled: false,
        autoReconnectOnNetworkSwitch: true,
        allowFreeOsMemoryOnDrop: true,
        themePreference: 'dark',
        themeMode: 'dark',
        languagePreference: 'zh-Hans',
        mtu: 1400
      });
      let currentSplit = makeSplitSnapshot();
      const preview = backupSvc.previewEncryptedRestore(
        exp.envelopeJson,
        passphrase,
        currentSettings,
        currentSplit,
        []
      );
      assert.equal(preview.ok, true);

      const ctrlCalls = {
        allowBg: [],
        lowPower: [],
        autoReconnect: [],
        freeOs: [],
        locale: [],
        bumpRev: 0,
        stopCalls: 0
      };
      const uiSyncCounts = {
        refreshSplit: 0,
        syncRuntime: 0,
        timerState: 0,
        widgetForced: 0
      };

      const inst = Object.assign(new IndexRestoreHarness(), {
        backupBusy: false,
        systemIsDarkMode: true,
        systemLanguageTag: 'zh-Hans',
        connState: ProbeModels.ConnectionState.CONNECTED,
        settingsSnap: currentSettings,
        backupRestorePreview: preview,
        backupStatusText: '',
        backupStatusIsError: false,
        settingsFeedbackText: '',
        scopeSyncStatus: { hasPendingChanges: true },
        splitResolution: { requiresScopeConfirmation: true },
        settingsStore: {
          getSnapshot: () => ({ ...currentSettings }),
          restoreSnapshot: (next) => {
            currentSettings = { ...next };
            return true;
          }
        },
        splitStore: {
          captureEditableSnapshot: () => structuredClone(currentSplit),
          restoreEditableSnapshot: (next) => {
            if (failSplitWrite) {
              return false;
            }
            currentSplit = structuredClone(next);
            return true;
          }
        },
        controller: {
          setAllowBackgroundRun: (v) => ctrlCalls.allowBg.push(v),
          setLowPowerMode: (v) => ctrlCalls.lowPower.push(v),
          setAutoReconnectEnabled: (v) => ctrlCalls.autoReconnect.push(v),
          setAllowFreeOsMemoryOnDrop: (v) => ctrlCalls.freeOs.push(v),
          setDisplayLocale: (v) => ctrlCalls.locale.push(v),
          bumpConfigRevision: () => { ctrlCalls.bumpRev += 1; },
          stopSession: () => { ctrlCalls.stopCalls += 1; }
        },
        collectExistingProfileIds: () => [],
        getResolvedLocale: () => LocaleMod.LocaleManager.resolveLocale(inst.settingsSnap.languagePreference, inst.systemLanguageTag),
        refreshSplitView: () => { uiSyncCounts.refreshSplit += 1; },
        syncRuntimeAndRefreshUi: () => { uiSyncCounts.syncRuntime += 1; },
        ensureForegroundDisplayTimerState: () => { uiSyncCounts.timerState += 1; },
        updateQuickSurfaceStatusText: (forced) => { if (forced) uiSyncCounts.widgetForced += 1; }
      });
      return { inst, ctrlCalls, uiSyncCounts, getSettings: () => currentSettings, getSplit: () => currentSplit };
    }

    // 1. Success path while CONNECTED: applies all runtime prefs immediately, prompts reconnect, NEVER auto-disconnects or auto-confirms!
    themeCalls.length = 0;
    const okRun = createHarnessInstance(false);
    okRun.inst.handleConfirmEncryptedRestore([]);
    assert.equal(okRun.inst.backupStatusIsError, false);
    assert.equal(okRun.ctrlCalls.stopCalls, 0, 'Must NEVER auto-disconnect active session on backup restore');
    assert.equal(okRun.ctrlCalls.bumpRev, 1);
    assert.deepEqual(okRun.ctrlCalls.allowBg, [false]);
    assert.deepEqual(okRun.ctrlCalls.lowPower, [true]);
    assert.deepEqual(okRun.ctrlCalls.autoReconnect, [false]);
    assert.deepEqual(okRun.ctrlCalls.freeOs, [false]);
    assert.deepEqual(okRun.ctrlCalls.locale, ['en']);
    assert.equal(themeCalls[themeCalls.length - 1].pref, 'light');
    assert.equal(okRun.uiSyncCounts.widgetForced, 1);
    assert.equal(okRun.getSplit().confirmedScopeFingerprint, '', 'Expanded scope confirmation must stay stripped');
    assert.ok(okRun.inst.backupStatusText.includes('未自动断开'));
    assert.ok(okRun.inst.backupStatusText.includes('不会自动确认扩大范围'));

    // 2. Failure + rollback path (split write fails -> settings roll back to prior): MUST ALSO resync theme, locale, controller prefs, and widgets!
    themeCalls.length = 0;
    const failRun = createHarnessInstance(true);
    failRun.inst.handleConfirmEncryptedRestore([]);
    assert.equal(failRun.inst.backupStatusIsError, true);
    assert.equal(failRun.ctrlCalls.stopCalls, 0);
    assert.deepEqual(failRun.ctrlCalls.allowBg, [true]);
    assert.deepEqual(failRun.ctrlCalls.lowPower, [false]);
    assert.deepEqual(failRun.ctrlCalls.autoReconnect, [true]);
    assert.deepEqual(failRun.ctrlCalls.freeOs, [true]);
    assert.deepEqual(failRun.ctrlCalls.locale, ['zh-Hans']);
    assert.equal(themeCalls[themeCalls.length - 1].pref, 'dark');
    assert.equal(failRun.uiSyncCounts.widgetForced, 1);
    assert.equal(failRun.uiSyncCounts.syncRuntime, 1);
  });
});
