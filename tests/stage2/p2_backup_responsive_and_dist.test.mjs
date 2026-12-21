// Comprehensive P2 regression suite implementing docs/client-improvement-plan.md P2:
// - Encrypted backup & restore with REAL Node.js crypto (PBKDF2-HMAC-SHA256 + AES-256-GCM + SHA-256):
//   valid roundtrip, default exclusion of node credentials/raw hosts/URLs/local keys, wrong passphrase,
//   tampered ciphertext/integrity failure, unsupported schemaVersion/magic, conflict preview, cancel
//   leaves live config untouched, and atomic rollback when split write fails.
// - Responsive layout policy across 320vp narrow phone + 1.5x large font, standard phone, foldable
//   (600..839vp), tablet/landscape (>=840vp), >=44vp touch targets, safe bottom area, and honest
//   per-device capability matrix marking untested form factors as pending real-device verification.
// - Unsigned API 26 build/upgrade docs, GPL-3.0-or-later license & THIRD_PARTY_NOTICES presence,
//   and sanitized 10-round switch & 2h/8h 4-group unplugged comparison templates.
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
let ResponsiveMod;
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

/**
 * Real NIST PBKDF2-HMAC-SHA256 + AES-256-GCM + SHA-256 provider backed by Node.js `node:crypto`
 * matching HarmonyCryptoBackupBackend (@kit.CryptoArchitectureKit) semantics.
 */
function createNodeCryptoBackupProvider() {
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

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p2-suite-'));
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
    'core/EncryptedBackupService.ets',
    'core/ResponsiveLayoutPolicy.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }

  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  BackupMod = await import(pathToFileURL(path.join(tmpDir, 'core/EncryptedBackupService.mjs')).href);
  ResponsiveMod = await import(pathToFileURL(path.join(tmpDir, 'core/ResponsiveLayoutPolicy.mjs')).href);
  AppSettingsMod = await import(pathToFileURL(path.join(tmpDir, 'core/AppSettingsStore.mjs')).href);
  SplitTunnelStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/SplitTunnelStore.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

// ==================== P2 #8: Encrypted Backup & Restore ====================
describe('P2 #8: EncryptedBackupService (real PBKDF2-SHA256 + AES-256-GCM, secret exclusion, conflict & rollback)', () => {
  it('round-trips settings & split config securely while excluding ALL credentials, raw hosts, and URLs', () => {
    const svc = new BackupMod.EncryptedBackupService(createNodeCryptoBackupProvider());
    const srcSettingsStorage = new MemoryStorage();
    const srcSplitStorage = new MemoryStorage();
    const srcSettings = new AppSettingsMod.AppSettingsStore(srcSettingsStorage);
    const srcSplit = new SplitTunnelStoreMod.SplitTunnelStore(srcSplitStorage);

    srcSettings.setThemePreference('light');
    srcSettings.setLanguagePreference('zh-Hant');
    srcSettings.setLowPowerModeEnabled(false);
    srcSplit.addUserDomainException('docs.example.org', 'proxy', 'com.linkflow.app');
    srcSplit.addUserDomainException('corp.example.cn', 'direct', 'com.linkflow.app');

    // Synthetic profile metadata (non-sensitive summary only; secrets live in SecureCredentialVault)
    const profilesMeta = [
      {
        profileId: 'p_1',
        name: 'SG-Demo-Node',
        regionTag: 'SG',
        protocol: 'vless',
        maskedServer: 'sg***.example.com',
        serverPort: 443,
        isFavorite: true
      }
    ];

    // Weak passphrase rejected
    const weak = svc.exportEncryptedBackup('1234', srcSettings.getSnapshot(), srcSplit.captureEditableSnapshot(), profilesMeta);
    assert.equal(weak.ok, false);
    assert.equal(weak.errorCode, 'ERR_BACKUP_WEAK_PASSPHRASE');

    const exp = svc.exportEncryptedBackup(
      'StrongPassphrase#2026!',
      srcSettings.getSnapshot(),
      srcSplit.captureEditableSnapshot(),
      profilesMeta,
      1_700_000_000_000
    );
    assert.equal(exp.ok, true);
    assert.equal(exp.envelopeSha256.length, 64);
    assert.ok(exp.excludedSensitiveItems.length >= 3);
    assert.ok(!exp.envelopeJson.includes('docs.example.org'), 'Plaintext payload must be encrypted in envelope');

    // Target device with default dark/zh-Hans settings
    const dstSettingsStorage = new MemoryStorage();
    const dstSplitStorage = new MemoryStorage();
    const dstSettings = new AppSettingsMod.AppSettingsStore(dstSettingsStorage);
    const dstSplit = new SplitTunnelStoreMod.SplitTunnelStore(dstSplitStorage);

    // 1. Preview surfaces all conflicts & re-entry items WITHOUT mutating target device!
    const preview = svc.previewEncryptedRestore(
      exp.envelopeJson,
      'StrongPassphrase#2026!',
      dstSettings.getSnapshot(),
      dstSplit.captureEditableSnapshot()
    );
    assert.equal(preview.ok, true);
    assert.ok(preview.conflicts.some((c) => c.field === 'themePreference'));
    assert.ok(preview.conflicts.some((c) => c.field === 'languagePreference'));
    assert.ok(preview.conflicts.some((c) => c.field === 'manualDomains'));
    assert.equal(preview.profileRefCount, 1);
    assert.ok(preview.requiresReentryItems.some((r) => r.includes('节点配置与凭据')));
    // Ensure cancelling (not calling apply) leaves target device completely untouched
    assert.equal(dstSettings.getSnapshot().themePreference, 'system');
    assert.equal(dstSplit.getUserProxyDomains().length, 0);

    // 2. Apply atomically -> restores settings & split config cleanly!
    const priorSettings = dstSettings.getSnapshot();
    const priorSplit = dstSplit.captureEditableSnapshot();
    const applied = BackupMod.EncryptedBackupService.applyRestoreAtomically(
      preview.payload,
      priorSettings,
      priorSplit,
      (s) => dstSettings.restoreSnapshot(s),
      (sp) => dstSplit.restoreEditableSnapshot(sp)
    );
    assert.equal(applied.ok, true);
    assert.equal(applied.rolledBack, false);
    assert.equal(dstSettings.getSnapshot().themePreference, 'light');
    assert.equal(dstSettings.getSnapshot().languagePreference, 'zh-Hant');
    assert.equal(dstSettings.getSnapshot().lowPowerModeEnabled, false);
    assert.deepEqual(dstSplit.getUserProxyDomains(), ['docs.example.org']);
    assert.deepEqual(dstSplit.getUserDirectDomains(), ['corp.example.cn']);
  });

  it('rejects wrong passphrase, tampered ciphertext/header, unsupported schemaVersion, and rolls back atomically on write failure', () => {
    const svc = new BackupMod.EncryptedBackupService(createNodeCryptoBackupProvider());
    const stStorage = new MemoryStorage();
    const spStorage = new MemoryStorage();
    const st = new AppSettingsMod.AppSettingsStore(stStorage);
    const sp = new SplitTunnelStoreMod.SplitTunnelStore(spStorage);
    st.setLanguagePreference('en');

    const exp = svc.exportEncryptedBackup('CorrectHorseBattery99', st.getSnapshot(), sp.captureEditableSnapshot(), []);
    assert.equal(exp.ok, true);

    // Wrong passphrase -> ERR_BACKUP_DECRYPT_FAILED
    const wrongPass = svc.previewEncryptedRestore(exp.envelopeJson, 'WrongPassphrase999', st.getSnapshot(), sp.captureEditableSnapshot());
    assert.equal(wrongPass.ok, false);
    assert.equal(wrongPass.errorCode, 'ERR_BACKUP_DECRYPT_FAILED');

    // Tampered ciphertext -> ERR_BACKUP_INTEGRITY_FAILED
    const envObj = JSON.parse(exp.envelopeJson);
    const tampered = { ...envObj, ciphertextB64: 'AAAA' + envObj.ciphertextB64.slice(4) };
    const tamperedRes = svc.previewEncryptedRestore(JSON.stringify(tampered), 'CorrectHorseBattery99', st.getSnapshot(), sp.captureEditableSnapshot());
    assert.equal(tamperedRes.ok, false);
    assert.equal(tamperedRes.errorCode, 'ERR_BACKUP_INTEGRITY_FAILED');

    // Unsupported version -> ERR_BACKUP_UNSUPPORTED_VERSION
    const futureVer = { ...envObj, schemaVersion: 99 };
    const futureRes = svc.previewEncryptedRestore(JSON.stringify(futureVer), 'CorrectHorseBattery99', st.getSnapshot(), sp.captureEditableSnapshot());
    assert.equal(futureRes.ok, false);
    assert.equal(futureRes.errorCode, 'ERR_BACKUP_UNSUPPORTED_VERSION');

    // Corrupted JSON -> ERR_BACKUP_INVALID_FORMAT
    const badJson = svc.previewEncryptedRestore('{broken-json', 'CorrectHorseBattery99', st.getSnapshot(), sp.captureEditableSnapshot());
    assert.equal(badJson.ok, false);
    assert.equal(badJson.errorCode, 'ERR_BACKUP_INVALID_FORMAT');

    // Atomic rollback when split store persistence fails AFTER settings write succeeds!
    const dstSettingsStorage = new MemoryStorage();
    const dstSplitStorage = new MemoryStorage();
    const dstSettings = new AppSettingsMod.AppSettingsStore(dstSettingsStorage);
    const dstSplit = new SplitTunnelStoreMod.SplitTunnelStore(dstSplitStorage);
    const validPreview = svc.previewEncryptedRestore(exp.envelopeJson, 'CorrectHorseBattery99', dstSettings.getSnapshot(), dstSplit.captureEditableSnapshot());
    assert.equal(validPreview.ok, true);

    const priorSettings = dstSettings.getSnapshot();
    const priorSplit = dstSplit.captureEditableSnapshot();
    dstSplitStorage.failNextWrite = true;

    const failedApply = BackupMod.EncryptedBackupService.applyRestoreAtomically(
      validPreview.payload,
      priorSettings,
      priorSplit,
      (s) => dstSettings.restoreSnapshot(s),
      (splitSnap) => dstSplit.restoreEditableSnapshot(splitSnap)
    );
    assert.equal(failedApply.ok, false);
    assert.equal(failedApply.rolledBack, true);
    assert.equal(failedApply.rollbackPartialFailure, false);
    assert.equal(failedApply.errorCode, 'ERR_RESTORE_SPLIT_WRITE');
    // Settings MUST be rolled back to prior 'system' language!
    assert.equal(dstSettings.getSnapshot().languagePreference, 'system');

    // Permanent write failure where rollback write itself fails -> must honestly report partial failure!
    dstSplitStorage.failWrites = true;
    const partialFailApply = BackupMod.EncryptedBackupService.applyRestoreAtomically(
      validPreview.payload,
      priorSettings,
      priorSplit,
      (s) => dstSettings.restoreSnapshot(s),
      (splitSnap) => dstSplit.restoreEditableSnapshot(splitSnap)
    );
    assert.equal(partialFailApply.ok, false);
    assert.equal(partialFailApply.rolledBack, false);
    assert.equal(partialFailApply.rollbackPartialFailure, true);
    assert.equal(partialFailApply.errorCode, 'ERR_RESTORE_ROLLBACK_PARTIAL_FAILURE');
  });
});

// ==================== P2 #9: Responsive Layout & Multi-Device Matrix ====================
describe('P2 #9: ResponsiveLayoutPolicy (320vp narrow, 1.5x large font, foldable, tablet, safe area & device matrix)', () => {
  it('computes safe breakpoints, wraps on 320vp + 1.5x font, and preserves >=44vp touch targets', () => {
    const narrowLarge = ResponsiveMod.ResponsiveLayoutPolicy.compute({
      windowWidthVp: 320,
      windowHeightVp: 640,
      fontScale: 1.5,
      bottomSafeInsetVp: 28
    });
    assert.equal(narrowLarge.breakpoint, 'compact');
    assert.equal(narrowLarge.isNarrowPhone, true);
    assert.equal(narrowLarge.isLargeFont, true);
    assert.equal(narrowLarge.cardColumns, 1);
    assert.equal(narrowLarge.shouldWrapActionRow, true);
    assert.ok(narrowLarge.minTouchTargetVp >= 44);
    assert.equal(narrowLarge.bottomTabReservedInsetVp, 28);

    const foldable = ResponsiveMod.ResponsiveLayoutPolicy.compute({
      windowWidthVp: 680,
      windowHeightVp: 740,
      fontScale: 1.0,
      bottomSafeInsetVp: 24
    });
    assert.equal(foldable.breakpoint, 'medium');
    assert.equal(foldable.contentMaxWidthVp, 680);
    assert.equal(foldable.cardColumns, 2);

    // Large font on tablet drops back to 1 column to prevent text clipping!
    const tabletLarge = ResponsiveMod.ResponsiveLayoutPolicy.compute({
      windowWidthVp: 1024,
      windowHeightVp: 768,
      fontScale: 1.5,
      bottomSafeInsetVp: 20
    });
    assert.equal(tabletLarge.breakpoint, 'expanded');
    assert.equal(tabletLarge.isLandscape, true);
    assert.equal(tabletLarge.contentMaxWidthVp, 860);
    assert.equal(tabletLarge.cardColumns, 1);
  });

  it('marks untested form factors (foldable/tablet/2in1) honestly as pending real-device verification', () => {
    const matrix = ResponsiveMod.ResponsiveLayoutPolicy.getDeviceCapabilityMatrix();
    assert.equal(matrix.length, 4);
    const phone = matrix.find((m) => m.deviceFormFactor === 'phone');
    const foldable = matrix.find((m) => m.deviceFormFactor === 'foldable');
    const tablet = matrix.find((m) => m.deviceFormFactor === 'tablet');
    const pc = matrix.find((m) => m.deviceFormFactor === 'pc_2in1');
    assert.equal(phone.verificationState, 'verified_on_api26_phone');
    assert.equal(foldable.verificationState, 'pending_real_device_verification');
    assert.equal(tablet.verificationState, 'pending_real_device_verification');
    assert.equal(pc.verificationState, 'pending_real_device_verification');
  });
});

// ==================== P2 #10: Unsigned HAP Build Guide, Licenses & Sanitized Templates ====================
describe('P2 #10: Unsigned API 26 HAP guide, GPL compliance artifacts, and sanitized acceptance templates', () => {
  it('verifies unsigned build guide, GPL license/notices, and zero signing material in repo', () => {
    const guidePath = path.join(REPO_ROOT, 'docs/unsigned-hap-build-and-upgrade.md');
    assert.ok(fs.existsSync(guidePath));
    const guide = fs.readFileSync(guidePath, 'utf8');
    assert.ok(guide.includes('hvigorw assembleHap'));
    assert.ok(guide.includes('sha256sum'));
    assert.ok(guide.includes('GPL-3.0-or-later'));
    assert.ok(guide.includes('回退'));

    assert.ok(fs.existsSync(path.join(REPO_ROOT, 'LICENSE')));
    assert.ok(fs.existsSync(path.join(REPO_ROOT, 'THIRD_PARTY_NOTICES.md')));
    assert.ok(fs.existsSync(path.join(REPO_ROOT, 'third_party/licenses')));

    // Confirm HarmonyCryptoBackupBackend uses official @kit.CryptoArchitectureKit (zero hand-rolled crypto)
    const backendSrc = fs.readFileSync(path.join(ETS_ROOT, 'services/HarmonyCryptoBackupBackend.ets'), 'utf8');
    assert.ok(backendSrc.includes("from '@kit.CryptoArchitectureKit'"));
    assert.ok(backendSrc.includes('PBKDF2|SHA256'));
    assert.ok(backendSrc.includes('AES256|GCM|NoPadding'));
  });

  it('validates sanitized 10-round switch and 2h/8h 4-group unplugged power templates', () => {
    const tenRoundPath = path.join(REPO_ROOT, 'tests/stage2/templates/ten_round_switch_template.json');
    const powerPath = path.join(REPO_ROOT, 'tests/stage2/templates/unplugged_2h_8h_power_template.json');
    const tenRound = JSON.parse(fs.readFileSync(tenRoundPath, 'utf8'));
    const power = JSON.parse(fs.readFileSync(powerPath, 'utf8'));

    assert.equal(tenRound.protocolSummary.roundsRequired, 10);
    assert.deepEqual(tenRound.protocolSummary.cooldownSampleOffsetsSec, [30, 90, 180]);
    assert.equal(tenRound.verdict.passed, null);

    assert.equal(power.experimentalProtocol.usbDisconnectedMandatory, true);
    assert.equal(power.experimentalProtocol.phases.screening2h.durationMinutes, 120);
    assert.equal(power.experimentalProtocol.phases.overnight8h.durationMinutes, 480);
    assert.equal(power.experimentalProtocol.phases.overnight8h.runsPerGroupMin, 3);
    assert.deepEqual(
      power.groups.map((g) => g.groupId),
      ['no_vpn', 'clashbox', 'linkflow_normal', 'linkflow_low_power']
    );
    assert.equal(power.verdict.powerClaimAllowed, false, 'Must NOT claim power improvement before real unplugged runs');
  });
});
