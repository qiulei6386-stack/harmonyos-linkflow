// P0 #4 regression suite:
// - VaultOpResult `.ok` failure detection across ProfileStore checkpoint rollback, subscription
//   internal rollback, post-persist vault cleanup, deleteProfileDetailed, and deleteSubscriptionSourceDetailed.
// - Single-profile deletion from a subscription bumps subscription `revision` so in-flight
//   refresh verification / commit rejects with ERR_SUBSCRIPTION_REVISION_CHANGED.
// - EncryptedBackupService preview -> delete local node B -> refreshPreviewAgainstLiveConfig
//   recomputes `missingNodeBindings` + `cleanPayload` from `canonicalSourcePayload`, blocks writing
//   unresolved missing node B with `ERR_BACKUP_UNRESOLVED_MISSING_NODE`, and fails with
//   `ERR_BACKUP_REPREVIEW_REQUIRED` when `canonicalSourcePayload` is absent.
// - Index.ets stale subscription previewToken guard: mismatched previewToken NEVER clears a newer preview.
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
const SELF_BUNDLE = 'com.linkflow.client.demo';

let tmpDir = '';
let ProbeModels;
let ProfileStoreMod;
let SecureVaultMod;
let SplitTunnelStoreMod;
let AppSettingsMod;
let BackupMod;

class ControllableVaultBackend {
  constructor() {
    this.available = true;
    this.items = new Map();
    this.failPutAliases = new Set();
    this.failRemoveAliases = new Set();
    this.failAllPuts = false;
    this.failAllRemoves = false;
  }
  isAvailable() {
    return this.available;
  }
  putSecret(alias, secretUtf8) {
    if (this.failAllPuts || this.failPutAliases.has(alias)) {
      return { ok: false, errorCode: 'ERR_VAULT_PUT_INJECTED', errorMessage: '模拟密钥库写入失败' };
    }
    this.items.set(alias, secretUtf8);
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
      return { ok: false, errorCode: 'ERR_VAULT_REMOVE_INJECTED', errorMessage: '模拟密钥库删除失败' };
    }
    this.items.delete(alias);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
}

class ControllableStorage {
  constructor() {
    this.map = new Map();
    this.failWrites = false;
  }
  readText(key) {
    return this.map.has(key) ? this.map.get(key) : null;
  }
  writeText(key, value) {
    return this.writeTextAtomic(key, value);
  }
  writeTextAtomic(key, value) {
    if (this.failWrites) {
      return false;
    }
    this.map.set(key, value);
    return true;
  }
  deleteKey(key) {
    this.map.delete(key);
    return true;
  }
  remove(key) {
    return this.deleteKey(key);
  }
}

function makeCandidate(label, host, port, uuid) {
  return {
    displayName: label,
    regionTag: 'SG',
    dedupHash: `${host}:${port}:${uuid.slice(0, 8)}`,
    profile: {
      profileId: '',
      label,
      protocol: 'vless',
      server: host,
      serverPort: port,
      credential: uuid,
      tlsEnabled: true,
      serverName: 'edge.example.com',
      cipherMethod: 'none',
      alterId: 0
    }
  };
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
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p0-vault-backup-'));
  const files = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'common/VpnConfigRules.ets',
    'common/SplitScopeFingerprint.ets',
    'common/PresetCatalog.ets',
    'core/FileStorageBackend.ets',
    'core/LocaleManager.ets',
    'core/HarmonyNativeAppProbeCatalog.ets',
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/AirportSubscriptionParser.ets',
    'core/ProfileImportParser.ets',
    'core/SecureCredentialVault.ets',
    'core/ProfileStore.ets',
    'core/ContainerHostPreset.ets',
    'core/AppSearchCatalogData.ets',
    'core/AppSearchEngine.ets',
    'core/SmartRoutingRules.ets',
    'core/PresetCardStatusFormatter.ets',
    'core/SplitServiceNodeRules.ets',
    'core/SplitTunnelStore.ets',
    'core/AppSettingsStore.ets',
    'core/EncryptedBackupService.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  SecureVaultMod = await import(pathToFileURL(path.join(tmpDir, 'core/SecureCredentialVault.mjs')).href);
  ProfileStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/ProfileStore.mjs')).href);
  SplitTunnelStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/SplitTunnelStore.mjs')).href);
  AppSettingsMod = await import(pathToFileURL(path.join(tmpDir, 'core/AppSettingsStore.mjs')).href);
  BackupMod = await import(pathToFileURL(path.join(tmpDir, 'core/EncryptedBackupService.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('P0 #4: VaultOpResult rollback checks, subscription revision, and backup refresh re-evaluation', () => {
  it('rollbackTransactionCheckpointDetailed detects VaultOpResult { ok: false } instead of truthy object coercion', () => {
    const storage = new ControllableStorage();
    const backend = new ControllableVaultBackend();
    const vault = new SecureVaultMod.SecureCredentialVault(backend);
    const store = new ProfileStoreMod.ProfileStore(storage, vault);

    const c1 = makeCandidate('Node-A', 'node-a.example.com', 443, '11111111-1111-4111-8111-111111111111');
    const first = store.commitCandidates([c1], 'single_uri');
    assert.equal(first.ok, true);
    const cp = store.captureTransactionCheckpoint();

    const c2 = makeCandidate('Node-B', 'node-b.example.com', 443, '22222222-2222-4222-8222-222222222222');
    const second = store.commitCandidates([c2], 'single_uri');
    assert.equal(second.ok, true);

    // Inject vault failures on both remove and put during rollback
    backend.failAllRemoves = true;
    backend.failAllPuts = true;
    const rb = store.rollbackTransactionCheckpointDetailed(cp);
    assert.equal(rb.ok, false, 'Rollback MUST report failure when VaultOpResult.ok is false');
    assert.equal(rb.vaultOk, false);
    assert.ok(rb.failedSteps.length >= 2, 'Should record sanitized failed steps for remove + restore');
    // Verify no secrets/hosts leaked into failedSteps
    const joined = rb.failedSteps.join(',');
    assert.equal(joined.includes('node-a.example.com'), false);
    assert.equal(joined.includes('11111111'), false);
  });

  it('commitSubscriptionImport surfaces partialRollbackFailure on failed rollback and vaultCleanupWarning on stale remove failure', () => {
    const storage = new ControllableStorage();
    const backend = new ControllableVaultBackend();
    const vault = new SecureVaultMod.SecureCredentialVault(backend);
    const store = new ProfileStoreMod.ProfileStore(storage, vault);

    const subUrl = 'https://sub.example.com/feed';
    const n1 = makeCandidate('Sub-1', 'sub1.example.com', 443, '33333333-3333-4333-8333-333333333333');
    const n2 = makeCandidate('Sub-2', 'sub2.example.com', 443, '44444444-4444-4444-8444-444444444444');
    const initRes = store.commitSubscriptionImport('DemoSub', subUrl, true, [n1, n2]);
    assert.equal(initRes.ok, true);
    const subId = store.listSubscriptions()[0].sourceId;

    // 1. Metadata persist fails AND vault rollback remove fails -> partialRollbackFailure === true
    storage.failWrites = true;
    backend.failAllRemoves = true;
    const n3 = makeCandidate('Sub-3', 'sub3.example.com', 443, '55555555-5555-4555-8555-555555555555');
    const failedRefresh = store.commitSubscriptionImport('DemoSub', subUrl, true, [n3], subId);
    assert.equal(failedRefresh.ok, false);
    assert.equal(failedRefresh.errorCode, 'ERR_METADATA_PERSIST_ROLLBACK_PARTIAL');
    assert.equal(failedRefresh.partialRollbackFailure, true);

    // 2. Metadata persist succeeds removing n2, but deleting stale n2 from vault fails -> vaultCleanupWarning set
    storage.failWrites = false;
    backend.failAllRemoves = true;
    const warnRefresh = store.commitSubscriptionImport('DemoSub', subUrl, true, [n1], subId);
    assert.equal(warnRefresh.ok, true);
    assert.ok(
      typeof warnRefresh.vaultCleanupWarning === 'string' && warnRefresh.vaultCleanupWarning.length > 0,
      'Must report non-empty vaultCleanupWarning when post-persist stale secret deletion fails'
    );
  });

  it('deleting a single profile from a subscription bumps revision and invalidates stale refresh preview', () => {
    const storage = new ControllableStorage();
    const backend = new ControllableVaultBackend();
    const vault = new SecureVaultMod.SecureCredentialVault(backend);
    const store = new ProfileStoreMod.ProfileStore(storage, vault);

    const subUrl = 'https://sub.example.com/rev-test';
    const n1 = makeCandidate('Rev-1', 'rev1.example.com', 443, '66666666-6666-4666-8666-666666666666');
    const n2 = makeCandidate('Rev-2', 'rev2.example.com', 443, '77777777-7777-4777-8777-777777777777');
    assert.equal(store.commitSubscriptionImport('RevSub', subUrl, true, [n1, n2]).ok, true);

    const subBefore = store.listSubscriptions()[0];
    const revBefore = subBefore.revision;
    assert.equal(revBefore, 1);
    const allProfiles = store.listProfiles();
    assert.equal(allProfiles.length, 2);

    // Delete single profile while simulating vault cleanup failure too
    backend.failAllRemoves = true;
    const delRes = store.deleteProfileDetailed(allProfiles[1].profileId);
    assert.equal(delRes.ok, true);
    assert.equal(delRes.metadataDeleted, true);
    assert.equal(delRes.vaultCleanupOk, false, 'deleteProfileDetailed MUST report vaultCleanupOk=false on vault remove error');
    assert.ok(delRes.failedVaultSteps.length >= 1);

    const subAfter = store.getSubscriptionMeta(subBefore.sourceId);
    assert.ok(subAfter !== null);
    assert.equal(subAfter.revision, revBefore + 1, 'Deleting a member node MUST bump subscription revision');

    const validation = store.verifySubscriptionForRefresh(subBefore.sourceId, revBefore, subUrl, false);
    assert.equal(validation.valid, false);
    assert.equal(validation.reasonCode, 'ERR_SUBSCRIPTION_REVISION_CHANGED');

    const staleCommit = store.commitSubscriptionImport(
      'RevSub',
      subUrl,
      true,
      [n1],
      subBefore.sourceId,
      undefined,
      revBefore,
      true
    );
    assert.equal(staleCommit.ok, false);
    assert.equal(staleCommit.errorCode, 'ERR_SUBSCRIPTION_REVISION_CHANGED');

    // deleteSubscriptionSourceDetailed also reports vault cleanup failure
    const delSubRes = store.deleteSubscriptionSourceDetailed(subBefore.sourceId);
    assert.equal(delSubRes.ok, true);
    assert.equal(delSubRes.vaultCleanupOk, false);
    assert.ok(delSubRes.failedVaultSteps.length >= 1);
  });

  it('EncryptedBackupService refreshes missingNodeBindings after local node B deletion and blocks unresolved writes', () => {
    const splitStorage = new ControllableStorage();
    const splitStore = new SplitTunnelStoreMod.SplitTunnelStore(splitStorage);
    const settingsStorage = new ControllableStorage();
    const settingsStore = new AppSettingsMod.AppSettingsStore(settingsStorage);
    const backupSvc = new BackupMod.EncryptedBackupService(createNodeCryptoProvider());

    // Configure real SplitTunnelStore with Google Translate -> node-a, Google Photos -> node-b
    assert.equal(splitStore.setAppTargetNode('cand_103_googlefanyi', 'node-a', 'Node-A', SELF_BUNDLE, true).ok, true);
    assert.equal(splitStore.setAppTargetNode('cand_079_googlephotos', 'node-b', 'Node-B', SELF_BUNDLE, true).ok, true);
    const exportedSplit = splitStore.captureEditableSnapshot();
    const exportedSettings = settingsStore.getSnapshot();

    const encRes = backupSvc.exportEncryptedBackup('StrongPass#2026', exportedSettings, exportedSplit, [], 1700000100000);
    assert.equal(encRes.ok, true);

    // 1. Initial preview while both node-a and node-b exist locally
    const preview = backupSvc.previewEncryptedRestore(
      encRes.envelopeJson,
      'StrongPass#2026',
      exportedSettings,
      exportedSplit,
      ['node-a', 'node-b']
    );
    assert.equal(preview.ok, true);
    assert.equal(preview.missingNodeBindings.length, 0);
    assert.ok(preview.canonicalSourcePayload !== undefined && preview.canonicalSourcePayload !== null);

    // 2. Local node-b is deleted BEFORE user confirms restore!
    let settingsApplied = 0;
    let splitApplied = 0;
    const staleApply = BackupMod.EncryptedBackupService.applyRestoreWithResolutions(
      preview.payload,
      [],
      exportedSettings,
      exportedSplit,
      preview.liveBaselineHash,
      ['node-a'],
      () => { settingsApplied += 1; return true; },
      () => { splitApplied += 1; return true; }
    );
    assert.equal(staleApply.ok, false);
    assert.equal(staleApply.errorCode, 'ERR_BACKUP_PREVIEW_STALE');
    assert.equal(settingsApplied, 0);
    assert.equal(splitApplied, 0);

    // 3. Even if caller bypasses hash check with stale payload pointing to deleted node-b, final gate blocks write!
    const bypassApply = BackupMod.EncryptedBackupService.applyRestoreWithResolutions(
      preview.payload,
      [],
      exportedSettings,
      exportedSplit,
      '',
      ['node-a'],
      () => { settingsApplied += 1; return true; },
      () => { splitApplied += 1; return true; }
    );
    assert.equal(bypassApply.ok, false);
    assert.equal(bypassApply.errorCode, 'ERR_BACKUP_UNRESOLVED_MISSING_NODE');
    assert.equal(settingsApplied, 0);
    assert.equal(splitApplied, 0);

    // 4. refreshPreviewAgainstLiveConfig recomputes missingNodeBindings from canonicalSourcePayload
    const refreshed = BackupMod.EncryptedBackupService.refreshPreviewAgainstLiveConfig(
      preview,
      exportedSettings,
      exportedSplit,
      ['node-a']
    );
    assert.equal(refreshed.ok, true);
    assert.ok(
      refreshed.missingNodeBindings.some((b) => b.missingProfileId === 'node-b' && b.serviceId === 'google_photos'),
      'Refreshed preview MUST detect newly missing node-b binding for google_photos'
    );
    assert.equal(
      refreshed.payload.splitConfig.serviceNodeOverrides.some((o) => o.profileId === 'node-b'),
      false,
      'Refreshed cleanPayload must strip missing node-b until user resolves it'
    );
    assert.equal(
      refreshed.payload.splitConfig.serviceNodeOverrides.some((o) => o.profileId === 'node-a'),
      true,
      'Valid node-a binding must be preserved'
    );

    // 5. Missing canonicalSourcePayload aborts with ERR_BACKUP_REPREVIEW_REQUIRED
    const brokenPrev = { ...preview, canonicalSourcePayload: null };
    const failedRefresh = BackupMod.EncryptedBackupService.refreshPreviewAgainstLiveConfig(
      brokenPrev,
      exportedSettings,
      exportedSplit,
      ['node-a']
    );
    assert.equal(failedRefresh.ok, false);
    assert.equal(failedRefresh.errorCode, 'ERR_BACKUP_REPREVIEW_REQUIRED');
  });

  it('distinguishes two affected bindings from one deleted local node and clears warnings when it returns', () => {
    const store = new SplitTunnelStoreMod.SplitTunnelStore(new ControllableStorage());
    const settings = new AppSettingsMod.AppSettingsStore(new ControllableStorage()).getSnapshot();
    const svc = new BackupMod.EncryptedBackupService(createNodeCryptoProvider());
    for (const id of ['cand_103_googlefanyi', 'cand_079_googlephotos']) {
      assert.equal(store.setAppTargetNode(id, 'shared', 'Shared node', SELF_BUNDLE, true).ok, true);
    }
    const split = store.captureEditableSnapshot();
    const backup = svc.exportEncryptedBackup('StrongPass#2026', settings, split, [], 1700000100000);
    assert.equal(backup.ok, true);
    const preview = svc.previewEncryptedRestore(backup.envelopeJson, 'StrongPass#2026', settings, split, ['shared']);
    assert.equal(preview.ok, true);
    const missing = BackupMod.EncryptedBackupService.refreshPreviewAgainstLiveConfig(preview, settings, split, []);
    assert.equal(missing.ok, true);
    assert.deepEqual(missing.missingNodeBindings.map(b => b.serviceId).sort(), ['google_photos', 'google_translate']);
    assert.match(missing.summaryZh, /2 项缺失节点绑定/);
    assert.match(missing.requiresReentryItems[0], /2 项.*绑定.*Shared node/);

    const rejected = BackupMod.EncryptedBackupService.applyRestoreWithResolutions(
      preview.payload, [], settings, split, '', [],
      () => assert.fail('must not write settings'), () => assert.fail('must not write split rules')
    );
    assert.equal(rejected.ok, false);
    assert.equal(rejected.errorCode, 'ERR_BACKUP_UNRESOLVED_MISSING_NODE');
    assert.match(rejected.errorMessage, /1 个节点/);

    const restored = BackupMod.EncryptedBackupService.refreshPreviewAgainstLiveConfig(missing, settings, split, ['shared']);
    assert.equal(restored.ok, true);
    assert.deepEqual(restored.missingNodeBindings, []);
    assert.doesNotMatch(restored.summaryZh, /缺失节点绑定/);
    assert.doesNotMatch(restored.requiresReentryItems.join(' '), /Shared node/);
    assert.deepEqual(restored.payload.splitConfig.serviceNodeOverrides.map(o => o.profileId), ['shared', 'shared']);
  });

  it('Index.ets guards previewToken mismatch without wiping newer active subscription previews', () => {
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    const revalStart = indexSrc.indexOf('private revalidatePendingSubscriptionRefresh(');
    const revalEnd = indexSrc.indexOf('private async handleConfirmSubscriptionRefresh(', revalStart);
    assert.ok(revalStart > 0 && revalEnd > revalStart);
    const revalBody = indexSrc.slice(revalStart, revalEnd);

    // First token mismatch branch must NOT invoke clearPendingSubscriptionRefresh
    const tokenGuardIdx = revalBody.indexOf('this.pendingRefreshPayload.previewToken !== pending.previewToken');
    const sourceCheckIdx = revalBody.indexOf('const sourceCheck:', tokenGuardIdx);
    assert.ok(tokenGuardIdx > 0 && sourceCheckIdx > tokenGuardIdx);
    const tokenBranch = revalBody.slice(tokenGuardIdx, sourceCheckIdx);
    assert.equal(
      tokenBranch.includes('this.clearPendingSubscriptionRefresh()'),
      false,
      'Mismatched previewToken branch must NOT clear a newer active pendingRefreshPayload'
    );

    // handleConfirmSubscriptionRefresh must only clear matching token
    const confirmEnd = indexSrc.indexOf('private handleCancelSubscriptionRefresh(', revalEnd);
    const confirmBody = indexSrc.slice(revalEnd, confirmEnd);
    assert.ok(
      confirmBody.includes('this.pendingRefreshPayload.previewToken === pending.previewToken'),
      'handleConfirmSubscriptionRefresh must guard clearPendingSubscriptionRefresh by previewToken'
    );
  });
});
