// P1 #7 & #8 Regression Suite (Clash proxy-groups precedence, Vault+Metadata Rollback Honesty,
// Subscription Refresh Preview Revalidation, Backup Container/Profile Baseline + Surgical Disable,
// BatchLatencyTestCoordinator Semaphore Leak Fix, Newer-Failure Latency Semantics, and 3-Locale i18n):
// 1. AirportSubscriptionParser: defined proxy-groups (including literal PROXY/Proxy/proxy) ALWAYS take
//    precedence over built-in PROXY keyword; relay/unsupported PROXY group is rejected; remappable
//    PROXY group strictly obeys skip/direct/follow_primary; custom DIRECT/REJECT/PASS group collisions
//    warn and fail closed; built-in keywords remain case-insensitive when not shadowed.
// 2. ProfileStore.rollbackTransactionCheckpointDetailed: detects SecureCredentialVault delete/save
//    failures AND metadata persist failures explicitly (never claims full rollback on partial failure);
//    Index.ets wires rollbackTransactionCheckpointDetailed and revalidates subscription preview tokens
//    + profile snapshot hash both before and after stopping an active session.
// 3. EncryptedBackupService: resolveServiceDisplayName returns real Chinese titles (never raw IDs);
//    preferredContainerHosts, preferredContainerServiceIds, containerDerivedServiceIds,
//    manualPresetSelections, and local existingProfileIds participate in liveBaselineHash and conflict
//    detection; disable_exception surgically removes ONLY scope bundles/services auto-added by THAT
//    disabled exception while preserving manualPresetSelections and unrelated active services.
// 4. BatchLatencyTestCoordinator.runSingle: cancelling in the microtask gap after acquireGlobalSlotForToken
//    releases the global semaphore slot (zero leaked slots); ProfileStore.evaluateLatencyDisplayState
//    ensures newer TCP or verified failures override older successes without blurring TCP vs tunnel latency.
// 5. LocaleManager & 4-locale string.json: exact key parity across zh-Hans, zh-Hant, en; zero CJK in
//    EN_BUNDLE and en_US string.json; ProfilesTabView/SettingsTabView/SplitTunnelTabView wire this.t().*.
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
let SecureVaultMod;
let ProfileStoreMod;
let BatchLatencyMod;
let AirportParserMod;
let SplitTunnelStoreMod;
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

class MemoryStorage {
  constructor() {
    this.map = new Map();
    this.failWrites = false;
  }
  readText(key) { return this.map.has(key) ? this.map.get(key) : null; }
  writeText(key, content) {
    if (this.failWrites) return false;
    this.map.set(key, content);
    return true;
  }
  writeTextAtomic(key, content) { return this.writeText(key, content); }
  deleteFile(key) { this.map.delete(key); return true; }
  deleteKey(key) { this.map.delete(key); }
  remove(key) { this.map.delete(key); return true; }
  exists(key) { return this.map.has(key); }
}

class FaultyVaultBackend {
  constructor() {
    this.available = true;
    this.items = new Map();
    this.failPutAliases = new Set();
    this.failRemoveAliases = new Set();
    this.failAllPuts = false;
    this.failAllRemoves = false;
  }
  isAvailable() { return this.available; }
  putSecret(alias, secret) {
    if (this.failAllPuts || this.failPutAliases.has(alias)) {
      return { ok: false, errorCode: 'ERR_HUKS_WRITE', errorMessage: 'synthetic vault put failure' };
    }
    this.items.set(alias, secret);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
  getSecret(alias) {
    if (!this.items.has(alias)) {
      return { ok: true, found: false, secretUtf8: '', errorCode: '', errorMessage: '' };
    }
    return { ok: true, found: true, secretUtf8: this.items.get(alias), errorCode: '', errorMessage: '' };
  }
  removeSecret(alias) {
    if (this.failAllRemoves || this.failRemoveAliases.has(alias)) {
      return { ok: false, errorCode: 'ERR_HUKS_REMOVE', errorMessage: 'synthetic vault delete failure' };
    }
    this.items.delete(alias);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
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

function makeCand(label, server, port, uuid) {
  return {
    displayName: label,
    regionTag: 'SG',
    dedupHash: `${server}:${port}:${uuid.slice(0, 8)}`,
    profile: {
      profileId: '',
      label,
      protocol: 'vless',
      server,
      serverPort: port,
      credential: uuid,
      tlsEnabled: true,
      serverName: 'edge.example.com',
      cipherMethod: 'none',
      alterId: 0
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

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p1-78-b5-'));
  const rels = [
    'common/ProbeModels.ets',
    'common/Sanitizer.ets',
    'common/SplitScopeFingerprint.ets',
    'common/VpnConfigRules.ets',
    'common/PresetCatalog.ets',
    'core/FileStorageBackend.ets',
    'core/LocaleManager.ets',
    'core/AppSettingsStore.ets',
    'core/AppSearchCatalogData.ets',
    'core/HarmonyNativeAppProbeCatalog.ets',
    'core/PresetCardStatusFormatter.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/ContainerHostPreset.ets',
    'core/AppSearchEngine.ets',
    'core/SmartRoutingRules.ets',
    'core/AirportSubscriptionParser.ets',
    'core/ProfileImportParser.ets',
    'core/SecureCredentialVault.ets',
    'core/ProfileStore.ets',
    'core/BatchLatencyTestCoordinator.ets',
    'core/SplitServiceNodeRules.ets',
    'core/SplitTunnelStore.ets',
    'core/EncryptedBackupService.ets'
  ];
  for (const r of rels) {
    transpileRelFile(r, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  SecureVaultMod = await import(pathToFileURL(path.join(tmpDir, 'core/SecureCredentialVault.mjs')).href);
  ProfileStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/ProfileStore.mjs')).href);
  BatchLatencyMod = await import(pathToFileURL(path.join(tmpDir, 'core/BatchLatencyTestCoordinator.mjs')).href);
  AirportParserMod = await import(pathToFileURL(path.join(tmpDir, 'core/AirportSubscriptionParser.mjs')).href);
  SplitTunnelStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/SplitTunnelStore.mjs')).href);
  BackupMod = await import(pathToFileURL(path.join(tmpDir, 'core/EncryptedBackupService.mjs')).href);
  LocaleMod = await import(pathToFileURL(path.join(tmpDir, 'core/LocaleManager.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('P1 #7a: Clash proxy-groups strict precedence over generic PROXY keyword', () => {
  it('rejects rules targeting a custom unsupported proxy-group literally named PROXY (e.g. type: relay)', () => {
    const yaml = [
      'proxy-groups:',
      '  - name: PROXY',
      '    type: relay',
      '    proxies:',
      '      - NodeA',
      '      - NodeB',
      'rules:',
      '  - DOMAIN-SUFFIX,example.org,PROXY',
      '  - DOMAIN,direct.example.cn,direct'
    ].join('\n');

    const preview = AirportParserMod.AirportSubscriptionParser.parseClashCompatibilityPreview(yaml);
    assert.deepEqual(preview.importableProxyDomains, [], 'relay PROXY group MUST NOT fall back to built-in PROXY');
    assert.deepEqual(preview.importableProxyExactDomains, []);
    assert.deepEqual(preview.importableDirectExactDomains, ['direct.example.cn'], 'case-insensitive built-in direct still works');
    const relayRule = preview.rules.find((r) => r.pattern === 'example.org');
    assert.ok(relayRule, 'rule for example.org must appear in preview');
    assert.equal(relayRule.importable, false);
    assert.equal(relayRule.mappedAction, 'unsupported');
    assert.match(relayRule.reason, /relay|暂不支持/);
  });

  it('obeys explicit remap choice (skip / direct / follow_primary) for a defined remappable PROXY select group', () => {
    const yaml = [
      'proxy-groups:',
      '  - name: Proxy',
      '    type: select',
      '    proxies:',
      '      - NodeA',
      'rules:',
      '  - DOMAIN-SUFFIX,alpha.example.com,PROXY',
      '  - DOMAIN,beta.example.com,Proxy'
    ].join('\n');

    // Default remap for select group is 'skip' -> must NOT silently treat as built-in PROXY!
    const defaultPreview = AirportParserMod.AirportSubscriptionParser.parseClashCompatibilityPreview(yaml);
    assert.deepEqual(defaultPreview.importableProxyDomains, []);
    assert.deepEqual(defaultPreview.importableProxyExactDomains, []);
    assert.deepEqual(defaultPreview.importableDirectDomains, []);
    assert.deepEqual(defaultPreview.importableDirectExactDomains, []);
    assert.equal(defaultPreview.rules.every((r) => r.importable === false), true);

    // Explicit remap -> direct
    const directPreview = AirportParserMod.AirportSubscriptionParser.reconcileClashCompatibilityWithExisting(
      defaultPreview, [], [], [], [], [{ groupName: 'Proxy', remap: 'direct' }]
    );
    assert.deepEqual(directPreview.importableDirectDomains, ['alpha.example.com']);
    assert.deepEqual(directPreview.importableDirectExactDomains, ['beta.example.com']);
    assert.deepEqual(directPreview.importableProxyDomains, []);

    // Explicit remap -> follow_primary
    const proxyPreview = AirportParserMod.AirportSubscriptionParser.reconcileClashCompatibilityWithExisting(
      defaultPreview, [], [], [], [], [{ groupName: 'PROXY', remap: 'follow_primary' }]
    );
    assert.deepEqual(proxyPreview.importableProxyDomains, ['alpha.example.com']);
    assert.deepEqual(proxyPreview.importableProxyExactDomains, ['beta.example.com']);
    assert.deepEqual(proxyPreview.importableDirectDomains, []);
  });

  it('warns and fails closed when a custom proxy-group collides with reserved built-in DIRECT or REJECT', () => {
    const yaml = [
      'proxy-groups:',
      '  - name: DIRECT',
      '    type: select',
      '    proxies:',
      '      - NodeA',
      'rules:',
      '  - DOMAIN-SUFFIX,ambiguous.example.com,DIRECT',
      '  - DOMAIN-SUFFIX,clean.example.com,proxy'
    ].join('\n');

    const preview = AirportParserMod.AirportSubscriptionParser.parseClashCompatibilityPreview(yaml);
    assert.equal(preview.warnings.some((w) => w.includes('DIRECT')), true, 'must warn on reserved built-in collision');
    assert.deepEqual(preview.importableDirectDomains, [], 'colliding DIRECT group must fail closed');
    assert.deepEqual(preview.importableProxyDomains, ['clean.example.com'], 'unshadowed case-insensitive proxy still imports');
    const ambigRule = preview.rules.find((r) => r.pattern === 'ambiguous.example.com');
    assert.ok(ambigRule);
    assert.equal(ambigRule.importable, false);
    assert.equal(ambigRule.mappedAction, 'unsupported');
  });
});

describe('P1 #7b: Honest Vault + Metadata Rollback & Subscription Preview Revalidation', () => {
  it('reports ok=false and exact failedSteps when vault delete/save fails during rollbackTransactionCheckpointDetailed', () => {
    const storage = new MemoryStorage();
    const vaultBackend = new FaultyVaultBackend();
    const vault = new SecureVaultMod.SecureCredentialVault(vaultBackend);
    const store = new ProfileStoreMod.ProfileStore(storage, vault);

    const c1 = makeCand('SG-Initial', '203.0.113.10', 443, '11111111-1111-4111-8111-111111111111');
    const c2 = makeCand('JP-New', '203.0.113.11', 443, '22222222-2222-4222-8222-222222222222');
    assert.equal(store.commitCandidates([c1], 'single_uri').ok, true);

    const cp = store.captureTransactionCheckpoint();
    assert.equal(store.commitCandidates([c2], 'single_uri').ok, true);
    assert.equal(store.listProfiles().length, 2);

    // Inject vault remove failure during rollback -> must NEVER falsely claim full rollback!
    vaultBackend.failAllRemoves = true;
    const rbVaultFail = store.rollbackTransactionCheckpointDetailed(cp);
    assert.equal(rbVaultFail.ok, false);
    assert.equal(rbVaultFail.vaultOk, false);
    assert.equal(rbVaultFail.metadataOk, true);
    assert.ok(rbVaultFail.failedSteps.some((s) => s.startsWith('delete_profile_secret:')));

    // Re-import c2 and inject metadata persist failure -> must report metadataOk=false
    vaultBackend.failAllRemoves = false;
    assert.equal(store.commitCandidates([c2], 'single_uri').ok, true);
    storage.failWrites = true;
    const rbMetaFail = store.rollbackTransactionCheckpointDetailed(cp);
    assert.equal(rbMetaFail.ok, false);
    assert.equal(rbMetaFail.metadataOk, false);
    assert.equal(rbMetaFail.failedSteps.includes('persist_metadata'), true);

    // Clean rollback succeeds completely
    storage.failWrites = false;
    const rbClean = store.rollbackTransactionCheckpointDetailed(cp);
    assert.equal(rbClean.ok, true);
    assert.equal(rbClean.vaultOk, true);
    assert.equal(rbClean.metadataOk, true);
    assert.deepEqual(rbClean.failedSteps, []);
    assert.equal(store.listProfiles().length, 1);
  });

  it('verifies Index.ets wires rollbackTransactionCheckpointDetailed and pre/post-stop subscription preview revalidation', () => {
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    assert.match(indexSrc, /rollbackTransactionCheckpointDetailed\s*\(/);
    assert.match(indexSrc, /formatCheckpointRollbackFailure\s*\(/);
    assert.match(indexSrc, /previewToken:\s*number/);
    assert.match(indexSrc, /profileIdsSnapshotHash:\s*string/);
    assert.match(indexSrc, /diffSignature:\s*string/);
    assert.match(indexSrc, /revalidatePendingSubscriptionRefresh\s*\(/);
    // Confirm handleConfirmSubscriptionRefresh validates BOTH before and after ensureSessionStoppedBeforeDelete
    const confirmIdx = indexSrc.indexOf('private async handleConfirmSubscriptionRefresh');
    assert.ok(confirmIdx > 0, 'handleConfirmSubscriptionRefresh must exist');
    const confirmSlice = indexSrc.slice(confirmIdx, confirmIdx + 3500);
    const stopPos = confirmSlice.indexOf('ensureSessionStoppedBeforeDelete');
    const firstReval = confirmSlice.indexOf('revalidatePendingSubscriptionRefresh');
    const secondReval = confirmSlice.indexOf('revalidatePendingSubscriptionRefresh', stopPos);
    assert.ok(firstReval > 0 && firstReval < stopPos, 'must revalidate pending preview BEFORE stopping active session');
    assert.ok(secondReval > stopPos, 'must revalidate pending preview AGAIN AFTER stopping active session');
  });
});

describe('P1 #7c: EncryptedBackupService Service Display Name, Container/Profile Baseline, and Surgical Disable', () => {
  it('resolves real Chinese service display names and hashes container prefs + local profile IDs into liveBaselineHash', () => {
    const SELF_BUNDLE = 'com.linkflow.client.demo';
    const svc = new BackupMod.EncryptedBackupService(createNodeCryptoProvider());
    const passphrase = 'Backup-Container-Baseline-2026!';

    const srcStorage = new MemoryStorage();
    const srcStore = new SplitTunnelStoreMod.SplitTunnelStore(srcStorage);
    assert.equal(srcStore.setAppTargetNode('cand_027_youtube', 'missing-us-node', 'US-Deleted', SELF_BUNDLE, true).ok, true);
    const exportedSplit = srcStore.captureEditableSnapshot();
    const exp = svc.exportEncryptedBackup(passphrase, makeSettings(), exportedSplit, [], 1700000100000);
    assert.equal(exp.ok, true);

    const liveSettings = makeSettings();
    const liveSplit = makeSplitSnapshot({
      preferredContainerHosts: ['com.droi.tong'],
      preferredContainerServiceIds: ['google_search'],
      containerDerivedServiceIds: ['google_search'],
      manualPresetSelections: [{
        stableId: 'cand_051_huaweiliulanqi',
        bundleName: 'com.huawei.hmos.browser',
        displayName: '华为浏览器',
        evidenceLevel: 'device_verified',
        selectedAtMs: 1700000000000
      }]
    });
    const localIdsA = ['local-primary', 'local-sg'];

    const preview = svc.previewEncryptedRestore(exp.envelopeJson, passphrase, liveSettings, liveSplit, localIdsA);
    assert.equal(preview.ok, true);
    const ytMissing = preview.missingNodeBindings.find((b) => b.serviceId === 'google_youtube');
    assert.ok(ytMissing, 'google_youtube missing binding must exist');
    assert.notEqual(ytMissing.appDisplayName, 'google_youtube', 'resolveServiceDisplayName must return human title, not raw serviceId');
    assert.match(ytMissing.appDisplayName, /YouTube/);

    // Drift #1: preferredContainerHosts changes after preview -> MUST abort with ERR_BACKUP_PREVIEW_STALE
    const driftedContainerSplit = makeSplitSnapshot({
      preferredContainerHosts: ['com.droi.tong', 'com.easy.hmos.abroad'],
      preferredContainerServiceIds: ['google_search'],
      containerDerivedServiceIds: ['google_search'],
      manualPresetSelections: [{
        stableId: 'cand_051_huaweiliulanqi',
        bundleName: 'com.huawei.hmos.browser',
        displayName: '华为浏览器',
        evidenceLevel: 'device_verified',
        selectedAtMs: 1700000000000
      }]
    });
    const staleContainerRes = BackupMod.EncryptedBackupService.applyRestoreWithResolutions(
      preview.payload,
      [{ bindingKind: 'service', stableId: '', serviceId: 'google_youtube', action: 'follow_primary' }],
      liveSettings,
      driftedContainerSplit,
      preview.liveBaselineHash,
      localIdsA,
      () => true,
      () => true
    );
    assert.equal(staleContainerRes.ok, false);
    assert.equal(staleContainerRes.errorCode, 'ERR_BACKUP_PREVIEW_STALE');

    // Drift #2: local existingProfileIds changes after preview (e.g. a local node deleted) -> MUST abort with ERR_BACKUP_PREVIEW_STALE
    const staleProfileRes = BackupMod.EncryptedBackupService.applyRestoreWithResolutions(
      preview.payload,
      [{ bindingKind: 'service', stableId: '', serviceId: 'google_youtube', action: 'follow_primary' }],
      liveSettings,
      liveSplit,
      preview.liveBaselineHash,
      ['local-primary'],
      () => true,
      () => true
    );
    assert.equal(staleProfileRes.ok, false);
    assert.equal(staleProfileRes.errorCode, 'ERR_BACKUP_PREVIEW_STALE');

    // Container diff appears in computeRestoreConflicts
    const refreshed = BackupMod.EncryptedBackupService.refreshPreviewAgainstLiveConfig(
      preview,
      liveSettings,
      driftedContainerSplit,
      localIdsA
    );
    assert.equal(
      refreshed.conflicts.some((c) => c.field === 'containerPreferences' || c.field === 'manualPresetSelections'),
      true,
      'container preferences & manual presets must appear in restore conflicts'
    );
  });

  it('surgically removes ONLY auto-added bundle/service on disable_exception while preserving manualPresetSelections and sibling active services', () => {
    const svc = new BackupMod.EncryptedBackupService(createNodeCryptoProvider());
    const passphrase = 'Backup-Surgical-Disable-2026!';

    // Construct a backup snapshot where:
    // - WeChat (com.tencent.wechat / cand_002_weixin) was auto-added ONLY by an exception targeting missing-node-1
    // - QQ (com.tencent.mqq / cand_001_qq) is in manualPresetSelections AND has an exception targeting missing-node-2
    // - YouTube (google_youtube) targets missing-node-3, while Google TV (google_play + google_youtube) targets local-sg
    const exportedSplit = makeSplitSnapshot({
      selectedBundles: ['com.huawei.hmos.browser', 'com.tencent.wechat', 'com.tencent.mqq'],
      enabledServiceIds: ['google_youtube', 'google_play'],
      manualPresetSelections: [
        {
          stableId: 'cand_001_qq',
          bundleName: 'com.tencent.mqq',
          displayName: 'QQ',
          evidenceLevel: 'reference_candidate',
          selectedAtMs: 1700000000000
        }
      ],
      appExceptions: [
        {
          stableId: 'cand_002_weixin',
          policy: 'force_vpn',
          targetProfileId: 'missing-node-1',
          targetProfileNameHint: 'Del-1',
          addedToAllowListByException: true,
          updatedAtMs: 1700000000000
        },
        {
          stableId: 'cand_001_qq',
          policy: 'force_vpn',
          targetProfileId: 'missing-node-2',
          targetProfileNameHint: 'Del-2',
          addedToAllowListByException: true,
          updatedAtMs: 1700000000000
        },
        {
          stableId: 'cand_109_googletv',
          policy: 'force_vpn',
          targetProfileId: 'local-sg',
          targetProfileNameHint: 'SG-Local',
          updatedAtMs: 1700000000000
        },
        {
          stableId: 'cand_027_youtube',
          policy: 'force_vpn',
          targetProfileId: 'missing-node-3',
          targetProfileNameHint: 'Del-3',
          updatedAtMs: 1700000000000
        }
      ],
      serviceNodeOverrides: [
        { serviceId: 'google_play', profileId: 'local-sg', profileNameHint: 'SG-Local', updatedAtMs: 1700000000000 },
        { serviceId: 'google_youtube', profileId: 'missing-node-3', profileNameHint: 'Del-3', updatedAtMs: 1700000000000 }
      ]
    });

    const exp = svc.exportEncryptedBackup(passphrase, makeSettings(), exportedSplit, [], 1700000200000);
    assert.equal(exp.ok, true);
    const liveSettings = makeSettings();
    const liveSplit = makeSplitSnapshot();
    const localIds = ['local-primary', 'local-sg'];
    const preview = svc.previewEncryptedRestore(exp.envelopeJson, passphrase, liveSettings, liveSplit, localIds);
    assert.equal(preview.ok, true);

    // Disable all missing bindings
    const resolutions = preview.missingNodeBindings.map((m) => ({
      bindingKind: m.bindingKind,
      stableId: m.stableId,
      serviceId: m.serviceId,
      action: 'disable_exception'
    }));

    let appliedSplit = null;
    const applyRes = BackupMod.EncryptedBackupService.applyRestoreWithResolutions(
      preview.payload,
      resolutions,
      liveSettings,
      liveSplit,
      preview.liveBaselineHash,
      localIds,
      () => true,
      (sp) => {
        appliedSplit = sp;
        return true;
      }
    );
    assert.equal(applyRes.ok, true);
    assert.ok(appliedSplit);
    // WeChat was auto-added strictly by the disabled exception -> surgically removed from selectedBundles!
    assert.equal(appliedSplit.selectedBundles.includes('com.tencent.wechat'), false);
    // QQ is protected by manualPresetSelections -> MUST remain in selectedBundles!
    assert.equal(appliedSplit.selectedBundles.includes('com.tencent.mqq'), true);
    // Browser was not auto-added by the disabled exception -> MUST remain!
    assert.equal(appliedSplit.selectedBundles.includes('com.huawei.hmos.browser'), true);
    // Google TV remains active and needs google_youtube -> google_youtube MUST NOT be stripped from enabledServiceIds!
    assert.equal(appliedSplit.enabledServiceIds.includes('google_youtube'), true);
    assert.equal(appliedSplit.enabledServiceIds.includes('google_play'), true);
  });
});

describe('P1 #8a: BatchLatencyTestCoordinator Semaphore Safety & Newer-Failure Latency Display State', () => {
  it('releases the global concurrency slot when runSingle is cancelled immediately after acquireGlobalSlotForToken resolves', async () => {
    const coord = new BatchLatencyMod.BatchLatencyTestCoordinator(1, () => 1700000000000);

    // Case 1: Immediate slot claim (globalInFlightCount becomes 1 synchronously inside acquireGlobalSlotForToken),
    // followed synchronously by cancel() BEFORE `await this.acquireGlobalSlotForToken(token)` resumes.
    let probe1Invoked = false;
    const p1 = coord.runSingle(
      { profileId: 'p1', label: 'Node-1' },
      async () => {
        probe1Invoked = true;
        return { reachable: true, latencyMs: 42 };
      }
    );
    assert.equal(coord.getGlobalInFlightCount(), 1, 'slot is claimed synchronously before await resumes');
    coord.cancel('page_leave');

    const res1 = await p1;
    assert.equal(res1.status, 'cancelled');
    assert.equal(probe1Invoked, false, 'cancelled probe must not start socket probeFn');
    assert.equal(coord.getGlobalInFlightCount(), 0, 'global semaphore slot MUST NOT leak when cancelled right after acquire');

    // Case 2: Queued waiter cancelled while slot is actively held inside probeFn -> zero leaked slots
    let holderStarted;
    const holderStartedPromise = new Promise((resolve) => { holderStarted = resolve; });
    let releaseHolder;
    const pHolder = coord.runSingle(
      { profileId: 'p-hold', label: 'Node-Hold' },
      () => new Promise((resolve) => {
        releaseHolder = () => resolve({ reachable: true, latencyMs: 40 });
        holderStarted();
      })
    );
    await holderStartedPromise;
    let queuedProbeInvoked = false;
    const pQueued = coord.runSingle(
      { profileId: 'p-wait', label: 'Node-Wait' },
      async () => {
        queuedProbeInvoked = true;
        return { reachable: true, latencyMs: 55 };
      }
    );
    assert.equal(coord.getGlobalInFlightCount(), 1);
    coord.cancel('profile_deleted');
    releaseHolder();
    const [resHold, resWait] = await Promise.all([pHolder, pQueued]);
    assert.equal(resHold.status, 'cancelled');
    assert.equal(resWait.status, 'cancelled');
    assert.equal(queuedProbeInvoked, false);
    assert.equal(coord.getGlobalInFlightCount(), 0);

    // Subsequent single probe must acquire the sole slot immediately without deadlocking!
    const res3 = await coord.runSingle(
      { profileId: 'p3', label: 'Node-3' },
      async () => ({ reachable: true, latencyMs: 38 })
    );
    assert.equal(res3.status, 'tcp_reachable');
    assert.equal(res3.tcpLatencyMs, 38);
    assert.equal(coord.getGlobalInFlightCount(), 0);
  });

  it('never masks a newer TCP or verified failure behind an older success in evaluateLatencyDisplayState and listProfiles', () => {
    const storage = new MemoryStorage();
    const vaultBackend = new FaultyVaultBackend();
    const vault = new SecureVaultMod.SecureCredentialVault(vaultBackend);
    const store = new ProfileStoreMod.ProfileStore(storage, vault);

    const c1 = makeCand('SG-Healthy', '203.0.113.20', 443, '33333333-3333-4333-8333-333333333333');
    const c2 = makeCand('JP-NewerTcpFail', '203.0.113.21', 443, '44444444-4444-4444-8444-444444444444');
    const c3 = makeCand('US-NewerVerFail', '203.0.113.22', 443, '55555555-5555-4555-8555-555555555555');
    assert.equal(store.commitCandidates([c1, c2, c3], 'single_uri').ok, true);

    const all = store.listProfiles();
    const p1 = all.find((p) => p.name === 'SG-Healthy');
    const p2 = all.find((p) => p.name === 'JP-NewerTcpFail');
    const p3 = all.find((p) => p.name === 'US-NewerVerFail');

    // p1: verified OK at t=2000
    store.recordLatencyCheckResult(p1.profileId, 48, 2000, 'tunnel_verified');
    // p2: verified OK at t=1000, THEN TCP check FAILS at t=2000
    store.recordLatencyCheckResult(p2.profileId, 35, 1000, 'tunnel_verified');
    store.recordTcpLatencyCheckResult(p2.profileId, -1, 2000);
    // p3: TCP OK at t=1000, THEN verified tunnel check FAILS at t=2000
    store.recordTcpLatencyCheckResult(p3.profileId, 60, 1000);
    store.recordLatencyCheckResult(p3.profileId, -1, 2000, 'tunnel_verified');

    const refreshed = store.listProfiles();
    const st1 = ProfileStoreMod.ProfileStore.evaluateLatencyDisplayState(refreshed.find((p) => p.profileId === p1.profileId));
    const st2 = ProfileStoreMod.ProfileStore.evaluateLatencyDisplayState(refreshed.find((p) => p.profileId === p2.profileId));
    const st3 = ProfileStoreMod.ProfileStore.evaluateLatencyDisplayState(refreshed.find((p) => p.profileId === p3.profileId));

    assert.equal(st1.effectiveStatus, 'verified_ok');
    assert.equal(st1.isCurrentlyAvailable, true);
    assert.equal(st1.effectiveMs, 48);
    assert.equal(st1.verifiedCheckedAtMs, 2000);
    assert.equal(st1.tcpCheckedAtMs, 0);

    assert.equal(st2.effectiveStatus, 'tcp_failed');
    assert.equal(st2.isCurrentlyAvailable, false);
    assert.equal(st2.hasNewerTcpFailureOverVerified, true);
    assert.equal(st2.olderVerifiedMs, 35);
    assert.equal(st2.verifiedCheckedAtMs, 1000);
    assert.equal(st2.tcpCheckedAtMs, 2000);

    assert.equal(st3.effectiveStatus, 'verified_failed');
    assert.equal(st3.isCurrentlyAvailable, false);
    assert.equal(st3.hasNewerVerifiedFailureOverTcp, true);
    assert.equal(st3.tcpCheckedAtMs, 1000);
    assert.equal(st3.verifiedCheckedAtMs, 2000);

    // availableOnly filter MUST drop both p2 and p3!
    const availOnly = store.listProfiles('', 'latency', true);
    assert.deepEqual(availOnly.map((p) => p.name), ['SG-Healthy']);

    // Legacy unknown-source record (lastVerifiedLatencyMs > 0 WITHOUT lastLatencySource or lastVerifiedCheckedAtMs)
    const legacyMeta = {
      ...refreshed[0],
      lastVerifiedLatencyMs: 74,
      lastLatencyCheckedAtMs: 1700000000000,
      lastVerifiedCheckedAtMs: 0,
      lastLatencyReachable: true,
      lastLatencySource: undefined,
      lastTcpLatencyMs: -1,
      lastTcpCheckedAtMs: 0,
      lastTcpReachable: null
    };
    const stLegacy = ProfileStoreMod.ProfileStore.evaluateLatencyDisplayState(legacyMeta);
    assert.equal(stLegacy.effectiveStatus, 'legacy_unverified');
    assert.equal(stLegacy.isLegacyUnknownSource, true);
    assert.equal(stLegacy.isCurrentlyAvailable, false);
    assert.equal(stLegacy.effectiveMs, 74);

    // When a NEWER verified success arrives at t=3000 for p2, it supersedes the older t=2000 TCP failure
    store.recordLatencyCheckResult(p2.profileId, 41, 3000, 'tunnel_verified');
    const st2Recovered = ProfileStoreMod.ProfileStore.evaluateLatencyDisplayState(
      store.listProfiles().find((p) => p.profileId === p2.profileId)
    );
    assert.equal(st2Recovered.effectiveStatus, 'verified_ok');
    assert.equal(st2Recovered.isCurrentlyAvailable, true);
    assert.equal(st2Recovered.effectiveMs, 41);
    assert.equal(st2Recovered.verifiedCheckedAtMs, 3000);
    assert.equal(st2Recovered.tcpCheckedAtMs, 2000);
  });

  it('preserves >200 Clash rules in structuredRules for lossless group remapping and reports truncation when exceeding cap', () => {
    const lines = [
      'proxy-groups:',
      '  - name: AI',
      '    type: select',
      '    proxies:',
      '      - NodeA',
      'rules:'
    ];
    for (let i = 0; i < 220; i++) {
      lines.push(`  - DOMAIN-SUFFIX,direct-${i}.example.cn,DIRECT`);
    }
    for (let i = 0; i < 15; i++) {
      lines.push(`  - DOMAIN,ai-${i}.example.org,AI`);
    }
    const preview = AirportParserMod.AirportSubscriptionParser.parseClashCompatibilityPreview(lines.join('\n'));
    assert.equal(preview.rules.length, 200, 'Display preview stays capped at 200');
    assert.equal(preview.structuredRules.length, 235, 'Structured rules retain all 235 rules beyond display cap');
    assert.equal(preview.totalRuleCount, 235);
    assert.equal(preview.truncatedStructuredRuleCount, 0);
    assert.equal(preview.cappedImportableDomainCount, 20, '220 direct rules exceed MAX_IMPORTABLE_DOMAINS=200 by 20');
    assert.ok(preview.warnings.some((w) => w.includes('截断')), 'Must warn when importable domain cap truncates rules');

    // Remapping AI -> follow_primary MUST pick up all 15 rules sitting at indices 220..234 (beyond display cap!)
    const remapped = AirportParserMod.AirportSubscriptionParser.reconcileClashCompatibilityWithExisting(
      preview, [], [], [], [], [{ groupName: 'AI', remap: 'follow_primary' }]
    );
    assert.equal(remapped.importableProxyExactDomains.length, 15);
    assert.ok(remapped.importableProxyExactDomains.includes('ai-14.example.org'));

    // Exceeding MAX_STRUCTURED_RULES=2000 reports truncatedStructuredRuleCount & explicit warning
    const hugeLines = ['rules:'];
    for (let i = 0; i < 2040; i++) {
      hugeLines.push(`  - DOMAIN,h-${i}.example.net,DIRECT`);
    }
    const hugePreview = AirportParserMod.AirportSubscriptionParser.parseClashCompatibilityPreview(hugeLines.join('\n'));
    assert.equal(hugePreview.totalRuleCount, 2040);
    assert.equal(hugePreview.truncatedStructuredRuleCount, 40);
    assert.ok(hugePreview.warnings.some((w) => w.includes('40') && w.includes('截断')));
  });
});

describe('P1 #8b: Complete 3-Locale LocaleManager & 4-Locale string.json Parity + UI Localization & Perf Wiring', () => {
  it('verifies zh-Hans, zh-Hant, and en LocaleManager bundles have exact key parity and zero CJK in English', () => {
    const zhHans = LocaleMod.LocaleManager.getBundle('zh-Hans');
    const zhHant = LocaleMod.LocaleManager.getBundle('zh-Hant');
    const en = LocaleMod.LocaleManager.getBundle('en');

    // VPN and notification consent now share one localized disclosure.
    for (const bundle of [zhHans, zhHant, en]) {
      assert.match(bundle.settingsPermVpnNotif, /VPN/);
      assert.match(bundle.settingsPermVpnNotif, /通知|notification/i);
    }

    const keysHans = Object.keys(zhHans).sort();
    const keysHant = Object.keys(zhHant).sort();
    const keysEn = Object.keys(en).sort();

    assert.deepEqual(keysHant, keysHans, 'zh-Hant and zh-Hans must have identical keys');
    assert.deepEqual(keysEn, keysHans, 'en and zh-Hans must have identical keys');

    const cjkRegex = /[\u4e00-\u9fff]/;
    const autonymKeys = new Set(['languageLabelZhHans', 'languageLabelZhHant']);
    for (const k of keysEn) {
      assert.ok(typeof en[k] === 'string' && en[k].trim().length > 0, `en.${k} must be non-empty`);
      if (!autonymKeys.has(k)) {
        assert.equal(cjkRegex.test(en[k]), false, `en.${k} must not contain CJK characters: ${en[k]}`);
      }
    }
    for (const k of keysHant) {
      assert.ok(typeof zhHant[k] === 'string' && zhHant[k].trim().length > 0, `zh-Hant.${k} must be non-empty`);
    }
  });

  it('verifies all 4 resources/*/element/string.json locales have exact key parity and zero CJK in en_US', () => {
    const locales = ['base', 'zh_TW', 'zh_HK', 'en_US'];
    const keySets = {};
    const cjkRegex = /[\u4e00-\u9fff]/;
    for (const loc of locales) {
      const fp = path.join(RES_ROOT, loc, 'element', 'string.json');
      assert.equal(fs.existsSync(fp), true, `missing ${fp}`);
      const doc = JSON.parse(fs.readFileSync(fp, 'utf8'));
      const entries = Array.isArray(doc.string) ? doc.string : [];
      keySets[loc] = entries.map((e) => e.name).sort();
      if (loc === 'en_US') {
        for (const e of entries) {
          assert.equal(cjkRegex.test(String(e.value)), false, `en_US string.json key ${e.name} must not contain CJK`);
        }
      }
    }
    for (const loc of locales.slice(1)) {
      assert.deepEqual(keySets[loc], keySets.base, `${loc}/element/string.json keys must match base`);
    }
  });

  it('verifies ProfilesTabView, SettingsTabView, SplitTunnelTabView, DiagnosticsLogView, Index, and Controller wire Batch 6 i18n, Clash expand, and perf dedup', () => {
    const profSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'ProfilesTabView.ets'), 'utf8');
    const setSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SettingsTabView.ets'), 'utf8');
    const splitSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'), 'utf8');
    const diagSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'DiagnosticsLogView.ets'), 'utf8');
    const idxSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    const ctrlSrc = fs.readFileSync(path.join(ETS_ROOT, 'core', 'ConnectionController.ets'), 'utf8');

    assert.match(profSrc, /this\.t\(\)\.profilesImportTitle/);
    assert.match(profSrc, /this\.t\(\)\.profilesLatencyNewerTcpFailed/);
    assert.match(profSrc, /this\.t\(\)\.profilesLatencyLegacyReview/);
    assert.match(profSrc, /this\.t\(\)\.profilesRevealInputBtn/);
    assert.match(profSrc, /clashGroupsExpanded/);
    assert.match(profSrc, /getTotalClashGroupCount\s*\(\)\s*>\s*6/);
    assert.match(profSrc, /ProfileStore\.evaluateLatencyDisplayState\s*\(/);
    assert.match(setSrc, /this\.t\(\)\.settingsPermInternet/);
    assert.match(setSrc, /this\.t\(\)\.settingsPermVpnNotif/);
    assert.match(setSrc, /this\.t\(\)\.settingsPermNetworkInfo/);
    assert.match(setSrc, /this\.t\(\)\.settingsPermLocalStorage/);
    assert.match(setSrc, /this\.t\(\)\.settingsPermEntryQuery/);
    assert.match(setSrc, /this\.t\(\)\.settingsBackupScopeReconfirmWarn/);
    assert.match(setSrc, /this\.t\(\)\.settingsBackupPreviewTextBtn/);
    assert.match(splitSrc, /this\.t\(\)\.splitPolicyOverseasDesc/);
    assert.match(splitSrc, /this\.t\(\)\.splitAdvancedAction/);
    assert.match(splitSrc, /this\.t\(\)\.splitRouteCheckBtn/);
    assert.match(splitSrc, /this\.t\(\)\.splitEmptyAppsTitle/);
    assert.match(splitSrc, /this\.t\(\)\.splitPendingReconnectTitle/);
    assert.match(splitSrc, /computeRouteContextSemanticKey\s*\(/);
    assert.match(diagSrc, /this\.t\(\)\.diagIpv6CoverageTitle/);
    assert.match(ctrlSrc, /syncOrReadStateForUi\s*\(/);
    assert.match(idxSrc, /cachedRulePackContextKey/);
    assert.match(idxSrc, /lastPlainSplitSyncKey/);
  });
});
