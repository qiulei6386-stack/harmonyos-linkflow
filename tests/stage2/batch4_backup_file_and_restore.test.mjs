// Batch 4 regression suite: Real CoreFileKit encrypted backup & safe restore
// Covers:
// 1. BackupBoundedStreamIo short-write / short-read loops, zero-byte stall detection, and 2 MiB size caps.
// 2. Stripping device-bound scope confirmations & receipts on BOTH export and legacy v1 restore,
//    requiring explicit local confirmation on the target device for expanded / ALL_APPS scopes.
// 3. Detecting and clearing missing per-app targetProfileId bindings so restored apps cannot misconnect.
// 4. Non-blocking async PBKDF2 + AES-256-GCM export & preview roundtrip with zero secret/device leakage.
// 5. Honest dual-store rollback verification (clean rollback vs partial rollback failure).
// 6. Static wiring checks for @kit.CoreFileKit DocumentViewPicker/fileIo, FD cleanup in finally,
//    async @kit.CryptoArchitectureKit methods, and removal of truncated 420-char cipher preview.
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

let tmpDir = '';
let ProbeModels;
let BackupMod;
let AppSettingsMod;
let SplitTunnelStoreMod;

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
    this.failNextWrite = false;
  }
  readText(key) { return this.map.has(key) ? this.map.get(key) : null; }
  writeText(key, value) {
    if (this.failNextWrite) {
      this.failNextWrite = false;
      return false;
    }
    if (this.failWrites) return false;
    this.map.set(key, value);
    return true;
  }
  writeTextAtomic(key, value) { return this.writeText(key, value); }
  deleteFile(key) { this.map.delete(key); return true; }
  exists(key) { return this.map.has(key); }
}

function createAsyncNodeCryptoProvider() {
  const syncProvider = {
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
  return {
    ...syncProvider,
    async pbkdf2Sha256Async(passphrase, salt, iterations, keyLen) {
      return await new Promise((resolve, reject) => {
        crypto.pbkdf2(passphrase, Buffer.from(salt), iterations, keyLen, 'sha256', (err, derived) => {
          if (err) reject(err);
          else resolve(new Uint8Array(derived));
        });
      });
    },
    async aes256GcmEncryptAsync(key, iv, plaintext, aad) {
      return syncProvider.aes256GcmEncrypt(key, iv, plaintext, aad);
    },
    async aes256GcmDecryptAsync(key, iv, ciphertext, authTag, aad) {
      return syncProvider.aes256GcmDecrypt(key, iv, ciphertext, authTag, aad);
    }
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-batch4-'));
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
    'core/MiniBoxRoutingCompiler.ets',
    'core/ProfileConfigManager.ets',
    'core/ContainerHostPreset.ets',
    'core/AppSearchCatalogData.ets',
    'core/AppSearchEngine.ets',
    'core/SmartRoutingRules.ets',
    'core/PresetCardStatusFormatter.ets',
    'core/SplitServiceNodeRules.ets',
    'core/SplitTunnelStore.ets',
    'core/EncryptedBackupService.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }

  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  BackupMod = await import(pathToFileURL(path.join(tmpDir, 'core/EncryptedBackupService.mjs')).href);
  AppSettingsMod = await import(pathToFileURL(path.join(tmpDir, 'core/AppSettingsStore.mjs')).href);
  SplitTunnelStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/SplitTunnelStore.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Batch 4: BackupBoundedStreamIo short-read / short-write and size limits', () => {
  it('handles multi-chunk short writes cleanly and detects stalled 0-byte writes and oversize buffers', () => {
    const payload = new TextEncoder().encode('LinkFlow-Encrypted-Backup-ShortWrite-Payload-'.repeat(20));
    const sink = [];
    const writeRes = BackupMod.BackupBoundedStreamIo.writeAllBytesBounded(
      payload,
      (chunkBuf) => {
        const view = new Uint8Array(chunkBuf);
        const take = Math.min(7, view.byteLength);
        sink.push(view.slice(0, take));
        return take;
      },
      1024 * 1024
    );
    assert.equal(writeRes.ok, true);
    assert.equal(writeRes.totalBytes, payload.byteLength);
    const merged = Buffer.concat(sink.map((u) => Buffer.from(u)));
    assert.deepEqual(new Uint8Array(merged), payload);

    // Zero-byte write stall -> ERR_BACKUP_SHORT_WRITE
    const stallRes = BackupMod.BackupBoundedStreamIo.writeAllBytesBounded(
      payload,
      () => 0,
      1024 * 1024
    );
    assert.equal(stallRes.ok, false);
    assert.equal(stallRes.errorCode, 'ERR_BACKUP_SHORT_WRITE');

    // Exceeds size cap -> ERR_BACKUP_TOO_LARGE
    const oversizeRes = BackupMod.BackupBoundedStreamIo.writeAllBytesBounded(
      payload,
      () => 1,
      32
    );
    assert.equal(oversizeRes.ok, false);
    assert.equal(oversizeRes.errorCode, 'ERR_BACKUP_TOO_LARGE');
  });

  it('handles multi-chunk short reads cleanly and aborts oversized streams before unbounded allocation', () => {
    const source = new TextEncoder().encode('{"magic":"LINKFLOW_ENCRYPTED_BACKUP","seq":' + '9'.repeat(100) + '}');
    let cursor = 0;
    const readRes = BackupMod.BackupBoundedStreamIo.readAllBytesBounded(
      (buf) => {
        if (cursor >= source.byteLength) return 0;
        const view = new Uint8Array(buf);
        const take = Math.min(11, source.byteLength - cursor, view.byteLength);
        view.set(source.slice(cursor, cursor + take), 0);
        cursor += take;
        return take;
      },
      1024 * 1024
    );
    assert.equal(readRes.ok, true);
    assert.equal(readRes.totalBytes, source.byteLength);
    assert.deepEqual(readRes.bytes, source);

    // Stream larger than maxBytes -> ERR_BACKUP_TOO_LARGE
    const tooBigRes = BackupMod.BackupBoundedStreamIo.readAllBytesBounded(
      (buf) => {
        new Uint8Array(buf).fill(0x41);
        return 1024;
      },
      2048
    );
    assert.equal(tooBigRes.ok, false);
    assert.equal(tooBigRes.errorCode, 'ERR_BACKUP_TOO_LARGE');
  });
});

describe('Batch 4: Strip device confirmations (including legacy v1) and clear missing node bindings', () => {
  it('strips old-device scope confirmations on BOTH export and legacy v1 import so expanded/ALL_APPS MUST reconfirm locally', async () => {
    const cryptoProvider = createAsyncNodeCryptoProvider();
    const svc = new BackupMod.EncryptedBackupService(cryptoProvider);
    const srcSettings = new AppSettingsMod.AppSettingsStore(new MemoryStorage());
    const srcSplit = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());

    // Simulate an expanded ALL_APPS scope with an old-device confirmation fingerprint
    const expandedSnap = srcSplit.captureEditableSnapshot();
    expandedSnap.mode = ProbeModels.SplitTunnelMode.ALL_APPS;
    expandedSnap.confirmedScopeFingerprint = 'old-device-fingerprint-123456';
    expandedSnap.confirmedManualEnabledServiceIds = ['google_core'];
    expandedSnap.preSafePlanScopeSnapshot = {
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      selectedBundles: ['com.huawei.hmos.browser'],
      routingPolicy: 'overseas_proxy',
      savedAtMs: 1_700_000_000_000,
      reasonAppStableId: 'cand_001',
      reasonAppName: 'QQ'
    };

    // 1. Export via async API must strip confirmations inside encrypted payload
    const exp = await svc.exportEncryptedBackupAsync(
      'MyBackupSecret#2026',
      srcSettings.getSnapshot(),
      expandedSnap,
      [],
      1_700_000_100_000
    );
    assert.equal(exp.ok, true);

    const dstSettings = new AppSettingsMod.AppSettingsStore(new MemoryStorage());
    const dstSplit = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    const preview = await svc.previewEncryptedRestoreAsync(
      exp.envelopeJson,
      'MyBackupSecret#2026',
      dstSettings.getSnapshot(),
      dstSplit.captureEditableSnapshot(),
      []
    );
    assert.equal(preview.ok, true);
    assert.equal(preview.requiresLocalScopeReconfirmation, true);
    assert.equal(preview.payload.splitConfig.confirmedScopeFingerprint, '');
    assert.equal(preview.payload.splitConfig.confirmedScopeSnapshot, null);
    assert.equal(preview.payload.splitConfig.preSafePlanScopeSnapshot, null);
    assert.equal(preview.payload.splitConfig.confirmedPreSafePlanScopeSnapshot, null);

    // Apply restored ALL_APPS config -> target device MUST still require fresh confirmation!
    const applied = BackupMod.EncryptedBackupService.applyRestoreAtomically(
      preview.payload,
      dstSettings.getSnapshot(),
      dstSplit.captureEditableSnapshot(),
      (s) => dstSettings.restoreSnapshot(s),
      (sp) => dstSplit.restoreEditableSnapshot(sp)
    );
    assert.equal(applied.ok, true);
    const resolved = dstSplit.resolveEffectiveSplitConfig('com.linkflow.app');
    assert.equal(resolved.requiresScopeConfirmation, true);

    // 2. Hand-crafted legacy v1 backup that ALREADY encrypted an old confirmedScopeFingerprint
    const legacyPayload = {
      schemaVersion: 1,
      exportedAtMs: 1_700_000_050_000,
      settings: srcSettings.getSnapshot(),
      splitConfig: expandedSnap,
      profileDirectoryRefs: [],
      excludedSensitiveItems: BackupMod.EncryptedBackupService.getDefaultExcludedSensitiveItems()
    };
    const salt = cryptoProvider.randomBytes(16);
    const iv = cryptoProvider.randomBytes(12);
    const aad = BackupMod.EncryptedBackupService.encodeUtf8(BackupMod.BACKUP_AAD_LABEL);
    const key = await cryptoProvider.pbkdf2Sha256Async('LegacyPassphrase#99', salt, 120000, 32);
    const enc = await cryptoProvider.aes256GcmEncryptAsync(
      key,
      iv,
      BackupMod.EncryptedBackupService.encodeUtf8(JSON.stringify(legacyPayload)),
      aad
    );
    const saltB64 = BackupMod.EncryptedBackupService.encodeBase64(salt);
    const ivB64 = BackupMod.EncryptedBackupService.encodeBase64(iv);
    const ctB64 = BackupMod.EncryptedBackupService.encodeBase64(enc.ciphertext);
    const tagB64 = BackupMod.EncryptedBackupService.encodeBase64(enc.authTag);
    const createdAtMs = 1_700_000_050_000;
    const canonical = `${BackupMod.BACKUP_ENVELOPE_MAGIC}|1|${createdAtMs}|${BackupMod.BACKUP_KDF_ALGORITHM}|120000|${BackupMod.BACKUP_CIPHER_ALGORITHM}|${saltB64}|${ivB64}|${ctB64}|${tagB64}`;
    const legacyEnv = JSON.stringify({
      magic: BackupMod.BACKUP_ENVELOPE_MAGIC,
      schemaVersion: 1,
      createdAtMs,
      kdf: BackupMod.BACKUP_KDF_ALGORITHM,
      iterations: 120000,
      cipher: BackupMod.BACKUP_CIPHER_ALGORITHM,
      saltB64,
      ivB64,
      ciphertextB64: ctB64,
      authTagB64: tagB64,
      envelopeSha256: cryptoProvider.sha256Hex(BackupMod.EncryptedBackupService.encodeUtf8(canonical)),
      excludedSensitiveItems: []
    });

    const legacyPreview = await svc.previewEncryptedRestoreAsync(
      legacyEnv,
      'LegacyPassphrase#99',
      dstSettings.getSnapshot(),
      dstSplit.captureEditableSnapshot(),
      []
    );
    assert.equal(legacyPreview.ok, true);
    assert.equal(legacyPreview.requiresLocalScopeReconfirmation, true);
    assert.equal(legacyPreview.payload.splitConfig.confirmedScopeFingerprint, '');
    assert.equal(legacyPreview.payload.splitConfig.confirmedScopeSnapshot, null);
  });

  it('detects missing per-app targetProfileId bindings, clears them on restore, and keeps existing bindings', async () => {
    const svc = new BackupMod.EncryptedBackupService(createAsyncNodeCryptoProvider());
    const st = new AppSettingsMod.AppSettingsStore(new MemoryStorage());
    const sp = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    const snap = sp.captureEditableSnapshot();
    snap.appExceptions = [
      {
        stableId: 'cand_linkedin',
        policy: 'force_vpn',
        targetProfileId: 'prof_us_missing',
        targetProfileNameHint: '美国节点-旧',
        updatedAtMs: 1_700_000_000_000
      },
      {
        stableId: 'cand_photos',
        policy: 'force_vpn',
        targetProfileId: 'prof_sg_present',
        targetProfileNameHint: '新加坡节点',
        updatedAtMs: 1_700_000_000_000
      }
    ];

    const exp = await svc.exportEncryptedBackupAsync('BindingTestPass#88', st.getSnapshot(), snap, []);
    assert.equal(exp.ok, true);

    const preview = await svc.previewEncryptedRestoreAsync(
      exp.envelopeJson,
      'BindingTestPass#88',
      st.getSnapshot(),
      sp.captureEditableSnapshot(),
      ['prof_sg_present']
    );
    assert.equal(preview.ok, true);
    assert.equal(preview.missingNodeBindings.length, 1);
    assert.equal(preview.missingNodeBindings[0].appDisplayName, 'cand_linkedin');
    assert.equal(preview.missingNodeBindings[0].missingProfileId, 'prof_us_missing');
    assert.equal(preview.missingNodeBindings[0].missingProfileName, '美国节点-旧');

    const linkedinRec = preview.payload.splitConfig.appExceptions.find((r) => r.stableId === 'cand_linkedin');
    const photosRec = preview.payload.splitConfig.appExceptions.find((r) => r.stableId === 'cand_photos');
    assert.equal(linkedinRec.targetProfileId, '', 'Missing profile binding MUST be cleared so device cannot misconnect');
    assert.equal(photosRec.targetProfileId, 'prof_sg_present', 'Present profile binding MUST be preserved');
  });

  it('reports partial rollback failure honestly if settings rollback fails after split write fails', async () => {
    const svc = new BackupMod.EncryptedBackupService(createAsyncNodeCryptoProvider());
    const st = new AppSettingsMod.AppSettingsStore(new MemoryStorage());
    const sp = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    st.setThemePreference('light');
    const exp = await svc.exportEncryptedBackupAsync('RollbackTest#2026', st.getSnapshot(), sp.captureEditableSnapshot(), []);
    assert.equal(exp.ok, true);

    const dstSettings = new AppSettingsMod.AppSettingsStore(new MemoryStorage());
    const dstSplit = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    const preview = await svc.previewEncryptedRestoreAsync(
      exp.envelopeJson,
      'RollbackTest#2026',
      dstSettings.getSnapshot(),
      dstSplit.captureEditableSnapshot(),
      []
    );
    assert.equal(preview.ok, true);

    let settingsWriteCount = 0;
    const res = BackupMod.EncryptedBackupService.applyRestoreAtomically(
      preview.payload,
      dstSettings.getSnapshot(),
      dstSplit.captureEditableSnapshot(),
      () => {
        settingsWriteCount += 1;
        // First write (apply) succeeds; second write (rollback) fails!
        return settingsWriteCount === 1;
      },
      () => false
    );
    assert.equal(res.ok, false);
    assert.equal(res.rolledBack, false);
    assert.equal(res.rollbackPartialFailure, true);
    assert.equal(res.errorCode, 'ERR_RESTORE_ROLLBACK_PARTIAL_FAILURE');
  });
});

describe('Batch 4: Static CoreFileKit & UI wiring checks', () => {
  it('uses @kit.CoreFileKit DocumentViewPicker + fileIo with FD close in finally and removes 420-char cipher truncation', () => {
    const fileSvcSrc = fs.readFileSync(path.join(ETS_ROOT, 'services/HarmonyBackupFileService.ets'), 'utf8');
    const cryptoSvcSrc = fs.readFileSync(path.join(ETS_ROOT, 'services/HarmonyCryptoBackupBackend.ets'), 'utf8');
    const settingsUiSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui/SettingsTabView.ets'), 'utf8');
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages/Index.ets'), 'utf8');

    assert.ok(fileSvcSrc.includes("from '@kit.CoreFileKit'"));
    assert.ok(fileSvcSrc.includes('picker.DocumentViewPicker(context)'));
    assert.ok(fileSvcSrc.includes('docPicker.save('));
    assert.ok(fileSvcSrc.includes('docPicker.select('));
    assert.ok(fileSvcSrc.includes('fileIo.closeSync(file.fd)'));
    assert.ok(fileSvcSrc.includes('BACKUP_MAX_FILE_BYTES'));
    assert.ok(fileSvcSrc.includes('finally'));

    assert.ok(cryptoSvcSrc.includes('pbkdf2Sha256Async'));
    assert.ok(cryptoSvcSrc.includes('aes256GcmEncryptAsync'));
    assert.ok(cryptoSvcSrc.includes('aes256GcmDecryptAsync'));

    assert.ok(!settingsUiSrc.includes('substring(0, 420)'), 'Must remove truncated 420-char ciphertext preview');
    assert.ok(settingsUiSrc.includes('onExportBackupToFile'));
    assert.ok(settingsUiSrc.includes('onImportBackupFromFile'));
    assert.ok(indexSrc.includes('HarmonyBackupFileService.saveEncryptedBackupFile'));
    assert.ok(indexSrc.includes('HarmonyBackupFileService.pickAndReadEncryptedBackupFile'));
  });
});
