// P1 #7 & #8 regression suite:
// - P1 #7a: Backup missing-node interactive resolution (rebind / disable_exception / follow_primary),
//           live-config drift rejection (ERR_BACKUP_PREVIEW_STALE) + refresh, invalid rebind rejection,
//           and stale preview clearing on picker open/cancel.
// - P1 #7b: Complete 6-screen trilingual localization (zh-Hans, zh-Hant, en) + 4-locale string.json parity.
// - P1 #8: Pure local-only route predictor ("会走哪条线路") with active-vs-draft comparison,
//          OS app-scope separation, exact SmartRoutingRules precedence, invalid dedicated node block,
//          container caveats, and zero network/disk/log persistence.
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
const RES_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'resources');

let tmpDir = '';
let ProbeModels;
let BackupMod;
let AppSettingsMod;
let LocaleMod;
let SmartRoutingMod;
let RoutePredictorMod;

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
    schemaVersion: 3,
    allowBackgroundRun: true,
    lowPowerModeEnabled: false,
    autoReconnectOnNetworkSwitch: true,
    themePreference: 'dark',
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

function makeNodeMeta(profileId, name) {
  return {
    profileId,
    name,
    protocol: 'vless',
    maskedServer: 'example.***',
    serverPort: 443,
    hasReality: true,
    regionTag: 'SG',
    sourceKind: 'manual',
    dedupHash: `hash_${profileId}`,
    createdAtMs: 1700000000000,
    updatedAtMs: 1700000000000,
    lastUsedAtMs: 0,
    lastVerifiedLatencyMs: -1,
    isFavorite: false
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p1-78-'));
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
    'core/ProfileConfigManager.ets',
    'core/ContainerHostPreset.ets',
    'core/AppSearchCatalogData.ets',
    'core/AppSearchEngine.ets',
    'core/SmartRoutingRules.ets',
    'core/PresetCardStatusFormatter.ets',
    'core/SplitTunnelStore.ets',
    'core/EncryptedBackupService.ets',
    'core/LocalRoutePredictor.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }

  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  BackupMod = await import(pathToFileURL(path.join(tmpDir, 'core/EncryptedBackupService.mjs')).href);
  AppSettingsMod = await import(pathToFileURL(path.join(tmpDir, 'core/AppSettingsStore.mjs')).href);
  LocaleMod = await import(pathToFileURL(path.join(tmpDir, 'core/LocaleManager.mjs')).href);
  SmartRoutingMod = await import(pathToFileURL(path.join(tmpDir, 'core/SmartRoutingRules.mjs')).href);
  RoutePredictorMod = await import(pathToFileURL(path.join(tmpDir, 'core/LocalRoutePredictor.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('P1 #7a: Encrypted backup missing-node resolution & live-config drift re-check', () => {
  it('detects missing app & service bindings, blocks stale preview on live drift, validates rebind targets, and applies per-binding resolutions while keeping confirmations stripped', () => {
    const svc = new BackupMod.EncryptedBackupService(createNodeCryptoProvider());
    const passphrase = 'LinkFlow-Safe-Backup-Passphrase-2026!';

    const exportedSettings = makeSettings({
      themePreference: 'light',
      languagePreference: 'en',
      lowPowerModeEnabled: true
    });
    const exportedSplit = makeSplitSnapshot({
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      selectedBundles: ['com.huawei.hmos.browser', 'com.droi.tong'],
      enabledServiceIds: ['google_youtube', 'google_photos', 'reddit_core'],
      confirmedScopeFingerprint: 'old-device-confirmed-fp-must-strip',
      appExceptions: [
        {
          stableId: 'cand_youtube',
          policy: 'force_vpn',
          updatedAtMs: 1700000001000,
          targetProfileId: 'deleted-us-node',
          targetProfileNameHint: 'US-Old'
        },
        {
          stableId: 'cand_reddit',
          policy: 'force_vpn',
          updatedAtMs: 1700000002000,
          targetProfileId: 'deleted-jp-node',
          targetProfileNameHint: 'JP-Old'
        },
        {
          stableId: 'cand_github',
          policy: 'force_vpn',
          updatedAtMs: 1700000003000,
          targetProfileId: 'local-sg',
          targetProfileNameHint: 'SG-Local'
        }
      ],
      serviceNodeOverrides: [
        {
          serviceId: 'google_photos',
          targetProfileId: 'deleted-sg-node',
          targetProfileNameHint: 'SG-Old',
          sourceAppStableId: 'cand_google_photos',
          updatedAtMs: 1700000004000
        }
      ]
    });

    const exp = svc.exportEncryptedBackup(exportedSettings, exportedSplit, [], passphrase, 1700000010000);
    assert.equal(exp.ok, true);

    const liveSettings = makeSettings({ themePreference: 'dark', lowPowerModeEnabled: false });
    const liveSplit = makeSplitSnapshot({ selectedBundles: ['com.huawei.hmos.browser'] });
    const localProfileIds = ['local-sg', 'local-us'];

    const preview = svc.previewEncryptedRestore(
      exp.envelopeJson,
      passphrase,
      liveSettings,
      liveSplit,
      localProfileIds
    );
    assert.equal(preview.ok, true);
    assert.ok(preview.liveBaselineHash && preview.liveBaselineHash.startsWith('live_'));
    assert.equal(preview.requiresLocalScopeReconfirmation, true);
    assert.equal(preview.payload.splitConfig.confirmedScopeFingerprint, '');
    assert.equal(preview.missingNodeBindings.length, 3);

    // 1. Live config drifts AFTER preview -> confirmation MUST abort with ERR_BACKUP_PREVIEW_STALE!
    const driftedSettings = makeSettings({ themePreference: 'dark', lowPowerModeEnabled: true });
    let settingsWriteCount = 0;
    let splitWriteCount = 0;
    const staleRes = BackupMod.EncryptedBackupService.applyRestoreWithResolutions(
      preview.payload,
      [],
      driftedSettings,
      liveSplit,
      preview.liveBaselineHash,
      localProfileIds,
      () => { settingsWriteCount++; return true; },
      () => { splitWriteCount++; return true; }
    );
    assert.equal(staleRes.ok, false);
    assert.equal(staleRes.errorCode, 'ERR_BACKUP_PREVIEW_STALE');
    assert.equal(settingsWriteCount, 0);
    assert.equal(splitWriteCount, 0);

    // 2. Refresh preview against drifted live config produces new baseline hash
    const refreshed = BackupMod.EncryptedBackupService.refreshPreviewAgainstLiveConfig(
      preview,
      driftedSettings,
      liveSplit
    );
    assert.equal(refreshed.ok, true);
    assert.notEqual(refreshed.liveBaselineHash, preview.liveBaselineHash);

    // 3. Rebinding to a non-existent profile ID (or when device has zero local nodes) MUST be rejected
    const badRebind = BackupMod.EncryptedBackupService.applyRestoreWithResolutions(
      refreshed.payload,
      [{ stableId: 'cand_youtube', action: 'rebind', targetProfileId: 'ghost-node', targetProfileName: 'Ghost' }],
      driftedSettings,
      liveSplit,
      refreshed.liveBaselineHash,
      localProfileIds,
      () => true,
      () => true
    );
    assert.equal(badRebind.ok, false);
    assert.equal(badRebind.errorCode, 'ERR_BACKUP_REBIND_TARGET_INVALID');

    const emptyDeviceRebind = BackupMod.EncryptedBackupService.applyRestoreWithResolutions(
      refreshed.payload,
      [{ stableId: 'cand_youtube', action: 'rebind', targetProfileId: 'local-us', targetProfileName: 'US' }],
      driftedSettings,
      liveSplit,
      refreshed.liveBaselineHash,
      [],
      () => true,
      () => true
    );
    assert.equal(emptyDeviceRebind.ok, false);
    assert.equal(emptyDeviceRebind.errorCode, 'ERR_BACKUP_REBIND_TARGET_INVALID');

    // 4. Apply explicit per-binding choices: rebind YouTube -> local-us, disable Reddit, rebind google_photos -> local-sg
    let appliedSettings = null;
    let appliedSplit = null;
    const applyOk = BackupMod.EncryptedBackupService.applyRestoreWithResolutions(
      refreshed.payload,
      [
        { stableId: 'cand_youtube', action: 'rebind', targetProfileId: 'local-us', targetProfileName: 'US-Local' },
        { stableId: 'cand_reddit', action: 'disable_exception' },
        {
          stableId: 'cand_google_photos',
          serviceId: 'google_photos',
          action: 'rebind',
          targetProfileId: 'local-sg',
          targetProfileName: 'SG-Local'
        }
      ],
      driftedSettings,
      liveSplit,
      refreshed.liveBaselineHash,
      localProfileIds,
      (s) => { appliedSettings = s; return true; },
      (sp) => { appliedSplit = sp; return true; }
    );
    assert.equal(applyOk.ok, true);
    assert.equal(appliedSettings.languagePreference, 'en');
    assert.equal(appliedSplit.confirmedScopeFingerprint, '');
    assert.equal(appliedSplit.appExceptions.find((e) => e.stableId === 'cand_reddit'), undefined);
    assert.equal(appliedSplit.appExceptions.find((e) => e.stableId === 'cand_youtube')?.targetProfileId, 'local-us');
    assert.equal(appliedSplit.appExceptions.find((e) => e.stableId === 'cand_github')?.targetProfileId, 'local-sg');
    assert.equal(
      appliedSplit.serviceNodeOverrides.find((o) => o.serviceId === 'google_photos')?.targetProfileId,
      'local-sg'
    );
  });

  it('static wiring ensures Index clears stale backup preview on picker open/cancel and refreshes on drift', () => {
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    assert.ok(indexSrc.includes('applyRestoreWithResolutions('));
    assert.ok(indexSrc.includes("res.errorCode === 'ERR_BACKUP_PREVIEW_STALE'"));
    assert.ok(indexSrc.includes('refreshPreviewAgainstLiveConfig('));
    assert.ok(indexSrc.includes('if (readRes.cancelled) {\n        this.backupRestorePreview = null;'));

    const settingsSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SettingsTabView.ets'), 'utf8');
    assert.ok(settingsSrc.includes("setMissingChoice(mb, 'rebind'"));
    assert.ok(settingsSrc.includes("setMissingChoice(mb, 'disable_exception'"));
    assert.ok(settingsSrc.includes("setMissingChoice(mb, 'follow_primary'"));
  });
});

describe('P1 #7b: Complete 6-screen trilingual localization (zh-Hans, zh-Hant, en)', () => {
  it('provides complete, non-empty, distinct bundles for zh-Hans, zh-Hant, and en with zero CJK leaks in English', () => {
    const hans = LocaleMod.LocaleManager.getBundle('zh-Hans');
    const hant = LocaleMod.LocaleManager.getBundle('zh-Hant');
    const en = LocaleMod.LocaleManager.getBundle('en');

    const hansKeys = Object.keys(hans).sort();
    const hantKeys = Object.keys(hant).sort();
    const enKeys = Object.keys(en).sort();
    assert.deepEqual(hantKeys, hansKeys);
    assert.deepEqual(enKeys, hansKeys);

    for (const k of hansKeys) {
      assert.equal(typeof hans[k], 'string');
      assert.equal(typeof hant[k], 'string');
      assert.equal(typeof en[k], 'string');
      assert.ok(hans[k].trim().length > 0, `zh-Hans key ${k} must be non-empty`);
      assert.ok(hant[k].trim().length > 0, `zh-Hant key ${k} must be non-empty`);
      assert.ok(en[k].trim().length > 0, `en key ${k} must be non-empty`);
      if (k !== 'languageLabelZhHans' && k !== 'languageLabelZhHant') {
        assert.equal(/[\u4e00-\u9fff]/.test(en[k]), false, `English bundle key ${k} must not contain CJK: ${en[k]}`);
      }
    }

    assert.notEqual(hans.settingsTitle, hant.settingsTitle);
    assert.notEqual(hans.splitRouteCheckTitle, hant.splitRouteCheckTitle);
    assert.notEqual(hans.settingsBackupActionRebind, hant.settingsBackupActionRebind);
  });

  it('maintains 100% key parity across all 4 HarmonyOS string.json locales and wires this.t() across all 6 screens', () => {
    const localeDirs = ['base', 'zh_TW', 'zh_HK', 'en_US'];
    let baselineKeys = null;
    for (const dir of localeDirs) {
      const parsed = JSON.parse(fs.readFileSync(path.join(RES_ROOT, dir, 'element', 'string.json'), 'utf8'));
      const keys = parsed.string.map((entry) => entry.name).sort();
      if (baselineKeys === null) {
        baselineKeys = keys;
      } else {
        assert.deepEqual(keys, baselineKeys, `${dir}/element/string.json keys diverged`);
      }
    }

    const sixScreens = [
      'HomeTabView.ets',
      'ProfilesTabView.ets',
      'SplitTunnelTabView.ets',
      'TrafficStatsView.ets',
      'SettingsTabView.ets',
      'DiagnosticsLogView.ets'
    ];
    for (const viewFile of sixScreens) {
      const src = fs.readFileSync(path.join(ETS_ROOT, 'ui', viewFile), 'utf8');
      assert.ok(src.includes('LocaleManager'), `${viewFile} must import LocaleManager`);
      assert.ok(src.includes('this.t().'), `${viewFile} must bind localized bundle via this.t()`);
    }
  });
});

describe('P1 #8: Pure local-only route predictor ("会走哪条线路")', () => {
  const nodes = [
    makeNodeMeta('node-primary', 'HK Primary'),
    makeNodeMeta('node-sg', 'SG Dedicated'),
    makeNodeMeta('node-us', 'US Dedicated')
  ];
  const serviceDoc = SmartRoutingMod.SmartRoutingRules.createBuiltinServiceGroups();

  it('normalizes URLs/ports/IPv6 cleanly and separates OS app-scope from domain routing', () => {
    assert.equal(RoutePredictorMod.LocalRoutePredictor.normalizeTargetInput('HTTPS://Translate.Google.COM:443/path?a=1#h'), 'translate.google.com');
    assert.equal(RoutePredictorMod.LocalRoutePredictor.normalizeTargetInput('[2400:3200::1]:443'), '2400:3200::1');

    const scope = {
      valid: true,
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      trustedApplications: ['com.huawei.hmos.browser'],
      blockedApplications: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: ['google_translate', 'google_search'],
      userDirectDomains: [],
      userProxyDomains: [],
      userDirectExactDomains: [],
      userProxyExactDomains: [],
      serviceNodeBindings: [
        {
          serviceId: 'google_translate',
          profileId: 'node-sg',
          profileName: 'SG Dedicated',
          outboundTag: 'proxy-node-sg',
          dnsServerTag: 'dns-node-sg'
        },
        {
          serviceId: 'google_search',
          profileId: 'node-us',
          profileName: 'US Dedicated',
          outboundTag: 'proxy-node-us',
          dnsServerTag: 'dns-node-us'
        }
      ],
      requiresScopeConfirmation: false,
      errorMessage: ''
    };

    // App outside ALLOW_LIST -> outside_app_scope (direct)
    const qqRes = RoutePredictorMod.LocalRoutePredictor.predictSingle(
      'translate.google.com',
      { label: 'QQ', bundleName: 'com.tencent.mqq' },
      scope,
      nodes,
      'node-primary',
      serviceDoc,
      'zh-Hans'
    );
    assert.equal(qqRes.category, 'outside_app_scope');

    // Domestic domain inside Huawei Browser -> predicted_direct
    const baiduRes = RoutePredictorMod.LocalRoutePredictor.predictSingle(
      'https://www.baidu.com/s?wd=linkflow',
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser' },
      scope,
      nodes,
      'node-primary',
      serviceDoc,
      'zh-Hans'
    );
    assert.equal(baiduRes.category, 'predicted_direct');

    // Specific subdomain translate.google.com beats google.com -> SG Dedicated; www.google.com -> US Dedicated
    const transRes = RoutePredictorMod.LocalRoutePredictor.predictSingle(
      'translate.google.com',
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser' },
      scope,
      nodes,
      'node-primary',
      serviceDoc,
      'zh-Hans'
    );
    assert.equal(transRes.category, 'predicted_dedicated_node');
    assert.equal(transRes.assignedProfileId, 'node-sg');

    const searchRes = RoutePredictorMod.LocalRoutePredictor.predictSingle(
      'www.google.com',
      { label: '华为浏览器', bundleName: 'com.huawei.hmos.browser' },
      scope,
      nodes,
      'node-primary',
      serviceDoc,
      'zh-Hans'
    );
    assert.equal(searchRes.category, 'predicted_dedicated_node');
    assert.equal(searchRes.assignedProfileId, 'node-us');
  });

  it('blocks deleted dedicated nodes instead of silently falling back to direct, discloses container caveats, and compares active vs draft', () => {
    const activeScope = {
      valid: true,
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      trustedApplications: ['com.droi.tong'],
      blockedApplications: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: ['google_translate'],
      userDirectDomains: [],
      userProxyDomains: [],
      userDirectExactDomains: [],
      userProxyExactDomains: [],
      serviceNodeBindings: [
        {
          serviceId: 'google_translate',
          profileId: 'node-us',
          profileName: 'US Dedicated',
          outboundTag: 'proxy-node-us',
          dnsServerTag: 'dns-node-us'
        }
      ],
      requiresScopeConfirmation: false,
      errorMessage: ''
    };
    const draftScopeChanged = {
      ...activeScope,
      serviceNodeBindings: [
        {
          serviceId: 'google_translate',
          profileId: 'node-sg',
          profileName: 'SG Dedicated',
          outboundTag: 'proxy-node-sg',
          dnsServerTag: 'dns-node-sg'
        }
      ]
    };

    const cmp = RoutePredictorMod.LocalRoutePredictor.compareActiveAndDraft(
      'translate.google.com',
      { label: '卓易通', bundleName: 'com.droi.tong', isContainerHost: true },
      activeScope,
      draftScopeChanged,
      nodes,
      'node-primary',
      serviceDoc,
      'zh-Hans'
    );
    assert.equal(cmp.differsFromActive, true);
    assert.equal(cmp.activeResult.assignedProfileId, 'node-us');
    assert.equal(cmp.draftResult.assignedProfileId, 'node-sg');
    assert.ok(cmp.draftResult.caveatSummary.length > 0);
    assert.ok(cmp.disclosureText.includes('本地'));

    // Deleted dedicated node MUST produce blocked_invalid_node (never direct!)
    const brokenDraft = {
      ...activeScope,
      serviceNodeBindings: [
        {
          serviceId: 'google_translate',
          profileId: 'node-deleted-999',
          profileName: 'Deleted Node',
          outboundTag: 'proxy-node-deleted-999',
          dnsServerTag: 'dns-node-deleted-999'
        }
      ]
    };
    const brokenRes = RoutePredictorMod.LocalRoutePredictor.predictSingle(
      'translate.google.com',
      { label: '卓易通', bundleName: 'com.droi.tong', isContainerHost: true },
      brokenDraft,
      nodes,
      'node-primary',
      serviceDoc,
      'en'
    );
    assert.equal(brokenRes.category, 'blocked_invalid_node');
    assert.ok(RoutePredictorMod.LocalRoutePredictor.getDisclosureText('en').includes('Local rule prediction'));
  });

  it('guarantees zero network/storage imports in LocalRoutePredictor and clears transient input on SplitTunnelTabView disappear', () => {
    const predictorSrc = fs.readFileSync(path.join(ETS_ROOT, 'core', 'LocalRoutePredictor.ets'), 'utf8');
    assert.equal(predictorSrc.includes('@kit.'), false);
    assert.equal(predictorSrc.includes('FileStorageBackend'), false);
    assert.equal(predictorSrc.includes('fetch('), false);

    const splitUiSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'), 'utf8');
    assert.ok(splitUiSrc.includes('aboutToDisappear(): void'));
    assert.ok(splitUiSrc.includes("this.routeCheckDomainInput = '';"));
    assert.ok(splitUiSrc.includes('this.routeCheckResult = null;'));
  });
});
