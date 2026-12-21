// P0 #1 Regression Suite (deferred execution until real-device verification window):
// 1. Typed exact-domain (Clash DOMAIN) cross-process parity between SplitTunnelStore,
//    SplitScopeFingerprint, ConnectionController -> SystemProbeService -> VpnProbeRequest,
//    and LinkFlowVpnExtensionAbility strict fingerprint verification (never skipping confirmation!).
// 2. Non-default scope + Clash DOMAIN import: unconfirmed fails with ERR_SCOPE_CONFIRMATION_REQUIRED;
//    once confirmed, UI candidate fingerprint === Extension canonicalized request fingerprint;
//    tampered/missing exact domains are still rejected by Extension!
// 3. Legacy `exact:<host>` persisted confirmation snapshot upgrades seamlessly on cold start
//    while tampered/invalid hashes remain rejected.
// 4. Add, edit, remove, cancelPendingScopeExpansion, persist-failure rollback, cold-start reload,
//    DNS/sing-box route parity (domain vs domain_suffix), and encrypted backup-restore roundtrip.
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
let SplitScopeFingerprintMod;
let SplitTunnelStoreMod;
let SmartRoutingRulesMod;
let ProfileConfigManagerMod;
let EncryptedBackupServiceMod;
let AppSettingsStoreMod;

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
  writeText(key, value) {
    if (this.failWrites) return false;
    this.map.set(key, value);
    return true;
  }
  writeTextAtomic(key, value) { return this.writeText(key, value); }
  deleteFile(key) { this.map.delete(key); return true; }
  exists(key) { return this.map.has(key); }
}

function makeNodeCrypto() {
  return {
    isAvailable: () => true,
    randomBytes: (len) => new Uint8Array(crypto.randomBytes(len)),
    sha256Hex: (data) => crypto.createHash('sha256').update(Buffer.from(data)).digest('hex'),
    pbkdf2Sha256: (passphrase, salt, iterations, keyLen) =>
      new Uint8Array(crypto.pbkdf2Sync(Buffer.from(passphrase, 'utf8'), Buffer.from(salt), iterations, keyLen, 'sha256')),
    aes256GcmEncrypt: (key, iv, plaintext, aad) => {
      const cipher = crypto.createCipheriv('aes-256-gcm', Buffer.from(key), Buffer.from(iv));
      cipher.setAAD(Buffer.from(aad));
      const ct = Buffer.concat([cipher.update(Buffer.from(plaintext)), cipher.final()]);
      return { ciphertext: new Uint8Array(ct), authTag: new Uint8Array(cipher.getAuthTag()) };
    },
    aes256GcmDecrypt: (key, iv, ciphertext, authTag, aad) => {
      const decipher = crypto.createDecipheriv('aes-256-gcm', Buffer.from(key), Buffer.from(iv));
      decipher.setAAD(Buffer.from(aad));
      decipher.setAuthTag(Buffer.from(authTag));
      return new Uint8Array(Buffer.concat([decipher.update(Buffer.from(ciphertext)), decipher.final()]));
    }
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-p0-exact-domain-'));
  const files = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'common/VpnConfigRules.ets',
    'common/SplitScopeFingerprint.ets',
    'common/PresetCatalog.ets',
    'core/FileStorageBackend.ets',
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
    'core/LocaleManager.ets',
    'core/AppSettingsStore.ets',
    'core/EncryptedBackupService.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  SplitScopeFingerprintMod = await import(pathToFileURL(path.join(tmpDir, 'common/SplitScopeFingerprint.mjs')).href);
  SplitTunnelStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/SplitTunnelStore.mjs')).href);
  SmartRoutingRulesMod = await import(pathToFileURL(path.join(tmpDir, 'core/SmartRoutingRules.mjs')).href);
  ProfileConfigManagerMod = await import(pathToFileURL(path.join(tmpDir, 'core/ProfileConfigManager.mjs')).href);
  EncryptedBackupServiceMod = await import(pathToFileURL(path.join(tmpDir, 'core/EncryptedBackupService.mjs')).href);
  AppSettingsStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/AppSettingsStore.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('P0 #1: Typed exact-domain (DOMAIN) cross-process parity, editing, rollback, and backup roundtrip', () => {
  it('computes identical fingerprints across SplitTunnelStore and Extension canonicalization after Clash DOMAIN import', () => {
    const storage = new MemoryStorage();
    const store = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    const selfBundle = 'com.linkflow.app';

    // Switch to non-default scope (Huawei Browser + Droitong) and confirm baseline
    const toggleRes = store.toggleManualPresetApp('cand_133_zhuoyitong', true, false, selfBundle);
    assert.equal(toggleRes.ok, true);
    store.setScopeExpansionConfirmed(true, selfBundle);

    // Import Clash DOMAIN (exact) and DOMAIN-SUFFIX rules
    const imp = store.importClashDomainRulesAtomically(
      ['direct-suffix.example'],
      ['proxy-suffix.example'],
      ['exact-direct.example.org'],
      ['api.exact-proxy.example.net'],
      selfBundle
    );
    assert.equal(imp.ok, true);
    assert.equal(imp.addedProxyExactCount, 1);
    assert.equal(imp.addedDirectExactCount, 1);

    // Must require fresh confirmation before connecting
    const unconfirmed = store.resolveEffectiveSplitConfig(selfBundle);
    assert.equal(unconfirmed.valid, false);
    assert.equal(unconfirmed.errorCode, 'ERR_SCOPE_CONFIRMATION_REQUIRED');
    assert.deepEqual(unconfirmed.userProxyExactDomains, ['api.exact-proxy.example.net']);
    assert.deepEqual(unconfirmed.userDirectExactDomains, ['exact-direct.example.org']);

    // User confirms expanded scope
    store.setScopeExpansionConfirmed(true, selfBundle);
    const confirmed = store.resolveEffectiveSplitConfig(selfBundle);
    assert.equal(confirmed.valid, true);
    assert.equal(confirmed.scopeExpansionConfirmed, true);

    // Simulate VPN Extension recomputing fingerprint from typed VpnProbeRequest fields
    const extScope = SplitScopeFingerprintMod.SplitScopeFingerprint.canonicalize(
      confirmed.mode,
      confirmed.trustedApplications,
      confirmed.blockedApplications,
      selfBundle,
      confirmed.routingPolicy,
      confirmed.enabledServiceIds,
      confirmed.userProxyDomains,
      confirmed.userDirectDomains,
      confirmed.rawServiceNodeBindingKeys ?? [],
      confirmed.userProxyExactDomains ?? [],
      confirmed.userDirectExactDomains ?? []
    );
    const extFp = SplitScopeFingerprintMod.SplitScopeFingerprint.computeFingerprint(extScope);
    assert.equal(extFp, confirmed.confirmedScopeFingerprint, 'UI and Extension fingerprints MUST match exactly');

    // Dropping exact domains from the request MUST mismatch and be rejected by Extension verification
    const droppedExactScope = SplitScopeFingerprintMod.SplitScopeFingerprint.canonicalize(
      confirmed.mode,
      confirmed.trustedApplications,
      confirmed.blockedApplications,
      selfBundle,
      confirmed.routingPolicy,
      confirmed.enabledServiceIds,
      confirmed.userProxyDomains,
      confirmed.userDirectDomains,
      confirmed.rawServiceNodeBindingKeys ?? [],
      [],
      []
    );
    const droppedFp = SplitScopeFingerprintMod.SplitScopeFingerprint.computeFingerprint(droppedExactScope);
    assert.notEqual(droppedFp, confirmed.confirmedScopeFingerprint, 'Missing exact domains MUST NOT pass Extension verification');

    // Static check: ConnectionController, SystemProbeService, ProbeModels, and Extension carry typed exact arrays
    const extSrc = fs.readFileSync(path.join(ETS_ROOT, 'vpn/LinkFlowVpnExtensionAbility.ets'), 'utf8');
    const ccSrc = fs.readFileSync(path.join(ETS_ROOT, 'core/ConnectionController.ets'), 'utf8');
    const svcSrc = fs.readFileSync(path.join(ETS_ROOT, 'services/SystemProbeService.ets'), 'utf8');
    assert.match(extSrc, /userProxyExactDomains/);
    assert.match(extSrc, /userDirectExactDomains/);
    assert.match(ccSrc, /userProxyExactDomains/);
    assert.match(svcSrc, /userProxyExactDomains/);
  });

  it('migrates legacy exact:<host> persisted confirmations on cold start while rejecting tampered hashes', () => {
    const storage = new MemoryStorage();
    const selfBundle = 'com.linkflow.app';
    const legacySnap = {
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      trustedApplications: ['com.huawei.hmos.browser'],
      blockedApplications: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: [],
      userProxyDomains: ['exact:api.legacy.example', 'suffix.legacy.example'],
      userDirectDomains: ['exact:login.direct.example'],
      serviceNodeBindings: []
    };
    const legacyFp = SplitScopeFingerprintMod.SplitScopeFingerprint.computeLegacyExactPrefixFingerprint(legacySnap);
    storage.writeTextAtomic(SplitTunnelStoreMod.SPLIT_TUNNEL_STORAGE_KEY, JSON.stringify({
      schemaVersion: 2,
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      selectedBundles: ['com.huawei.hmos.browser'],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: [],
      userDirectDomains: [],
      userProxyDomains: ['suffix.legacy.example'],
      userDirectExactDomains: ['login.direct.example'],
      userProxyExactDomains: ['api.legacy.example'],
      confirmedScopeFingerprint: legacyFp,
      confirmedScopeSnapshot: legacySnap
    }));

    const reloaded = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    const res = reloaded.resolveEffectiveSplitConfig(selfBundle);
    assert.equal(res.valid, true, 'Valid legacy exact:<host> confirmation MUST migrate cleanly');
    assert.equal(res.scopeExpansionConfirmed, true);
    assert.deepEqual(res.userProxyExactDomains, ['api.legacy.example']);
    assert.deepEqual(res.userDirectExactDomains, ['login.direct.example']);
    assert.equal(res.confirmedScopeFingerprint, SplitScopeFingerprintMod.SplitScopeFingerprint.computeFingerprint(legacySnap));

    // Tampered hash MUST still be rejected
    const badStorage = new MemoryStorage();
    badStorage.writeTextAtomic(SplitTunnelStoreMod.SPLIT_TUNNEL_STORAGE_KEY, JSON.stringify({
      schemaVersion: 2,
      mode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      selectedBundles: ['com.huawei.hmos.browser'],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: [],
      userDirectDomains: [],
      userProxyDomains: ['suffix.legacy.example'],
      userDirectExactDomains: ['login.direct.example'],
      userProxyExactDomains: ['api.legacy.example'],
      confirmedScopeFingerprint: 'lfscope2_00000000deadbeef',
      confirmedScopeSnapshot: legacySnap
    }));
    const badStore = new SplitTunnelStoreMod.SplitTunnelStore(badStorage);
    const badRes = badStore.resolveEffectiveSplitConfig(selfBundle);
    assert.equal(badRes.valid, false);
    assert.equal(badRes.errorCode, 'ERR_SCOPE_CONFIRMATION_REQUIRED');
  });

  it('supports add, edit, delete, cancelPendingScopeExpansion, persist rollback, and cold-start reload for exact domains', () => {
    const storage = new MemoryStorage();
    const store = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    const selfBundle = 'com.linkflow.app';

    // Add exact proxy rule -> requires confirmation -> confirm
    const addRes = store.addUserDomainException('api.one.example', 'proxy', selfBundle, 'exact');
    assert.equal(addRes.ok, true);
    assert.equal(addRes.requiresConfirmation, true);
    store.setScopeExpansionConfirmed(true, selfBundle);

    // Edit exact proxy rule to a new exact host
    const editRes = store.updateUserDomainException('api.one.example', 'proxy', 'exact', 'api.two.example', 'proxy', 'exact', selfBundle);
    assert.equal(editRes.ok, true);
    assert.equal(editRes.requiresConfirmation, true);

    // Cancel pending scope expansion -> MUST restore api.one.example and drop api.two.example!
    store.cancelPendingScopeExpansion();
    const afterCancel = store.resolveEffectiveSplitConfig(selfBundle);
    assert.deepEqual(afterCancel.userProxyExactDomains, ['api.one.example']);
    assert.equal(afterCancel.valid, true);

    // Persist failure rollback on add/edit/remove
    storage.failWrites = true;
    const failedAdd = store.addUserDomainException('api.fail.example', 'proxy', selfBundle, 'exact');
    assert.equal(failedAdd.ok, false);
    const failedEdit = store.updateUserDomainException('api.one.example', 'proxy', 'exact', 'api.mutated.example', 'direct', 'suffix', selfBundle);
    assert.equal(failedEdit.ok, false);
    const failedDel = store.removeUserDomainException('api.one.example', 'proxy', selfBundle, 'exact');
    assert.equal(failedDel.ok, false);
    storage.failWrites = false;
    assert.deepEqual(store.resolveEffectiveSplitConfig(selfBundle).userProxyExactDomains, ['api.one.example']);

    // Cold-start reload preserves exact domain
    const coldStore = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    const coldRes = coldStore.resolveEffectiveSplitConfig(selfBundle);
    assert.deepEqual(coldRes.userProxyExactDomains, ['api.one.example']);
    assert.equal(coldRes.valid, true);

    // Delete exact domain
    const delRes = coldStore.removeUserDomainException('api.one.example', 'proxy', selfBundle, 'exact');
    assert.equal(delRes.ok, true);
    assert.deepEqual(coldStore.resolveEffectiveSplitConfig(selfBundle).userProxyExactDomains, []);
  });

  it('compiles exact domains into sing-box domain (not domain_suffix) and preserves them through encrypted backup roundtrip', () => {
    const profile = {
      profileId: 'p_vless',
      label: 'Node A',
      protocol: 'vless',
      server: '203.0.113.10',
      serverPort: 443,
      credential: '11111111-1111-4111-8111-111111111111',
      tlsEnabled: true,
      serverName: 'example.com',
      cipherMethod: '',
      alterId: 0,
      reality: {
        publicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        shortId: 'abcd',
        fingerprint: 'chrome',
        flow: 'xtls-rprx-vision'
      }
    };
    const dnsPolicy = {
      bootstrapServerIp: '223.5.5.5',
      remoteDnsServer: '1.1.1.1',
      remoteDnsType: 'tls',
      bypassPrivateCidrs: true,
      directDnsServerIp: '223.5.5.5'
    };
    const tunConfig = {
      tunAddressCidr: '172.19.0.1/30',
      mtu: 1500,
      stack: 'gvisor',
      splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      splitBundleNames: ['com.huawei.hmos.browser'],
      acceptIpv6: false
    };
    const built = ProfileConfigManagerMod.ProfileConfigManager.buildSingBoxConfig(
      profile,
      dnsPolicy,
      tunConfig,
      {
        routingPolicy: 'designated_only',
        enabledServiceIds: [],
        userDirectDomains: ['direct-sub.example'],
        userProxyDomains: ['proxy-sub.example'],
        userDirectExactDomains: ['only-host.direct.example'],
        userProxyExactDomains: ['only-host.proxy.example']
      }
    );
    assert.equal(built.valid, true, built.validation.errors.join('; '));
    const cfg = JSON.parse(built.configJson);
    const hasExactProxyRoute = cfg.route.rules.some(
      (r) => r.outbound === 'proxy' && Array.isArray(r.domain) && r.domain.includes('only-host.proxy.example') && !Array.isArray(r.domain_suffix)
    );
    const hasExactDirectDns = cfg.dns.rules.some(
      (r) => r.server === 'dns-direct' && Array.isArray(r.domain) && r.domain.includes('only-host.direct.example')
    );
    assert.equal(hasExactProxyRoute, true, 'Exact proxy domain must compile to sing-box route.rules[].domain');
    assert.equal(hasExactDirectDns, true, 'Exact direct domain must compile to sing-box dns.rules[].domain');

    // Backup export + restore preview roundtrip preserves exact domains and strips old confirmation
    const storage = new MemoryStorage();
    const store = new SplitTunnelStoreMod.SplitTunnelStore(storage);
    store.addUserDomainException('only-host.proxy.example', 'proxy', 'com.linkflow.app', 'exact');
    store.addUserDomainException('only-host.direct.example', 'direct', 'com.linkflow.app', 'exact');
    store.setScopeExpansionConfirmed(true, 'com.linkflow.app');

    const settingsStore = new AppSettingsStoreMod.AppSettingsStore(new MemoryStorage());
    const backupSvc = new EncryptedBackupServiceMod.EncryptedBackupService(makeNodeCrypto());
    const exp = backupSvc.exportEncryptedBackup('StrongPass!2026', settingsStore.getSnapshot(), store.captureEditableSnapshot(), [], 1000);
    assert.equal(exp.ok, true);

    const freshSplit = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    const preview = backupSvc.previewEncryptedRestore(exp.envelopeJson, 'StrongPass!2026', settingsStore.getSnapshot(), freshSplit.captureEditableSnapshot(), []);
    assert.equal(preview.ok, true);
    assert.equal(preview.requiresLocalScopeReconfirmation, true);
    assert.deepEqual(preview.payload.splitConfig.userProxyExactDomains, ['only-host.proxy.example']);
    assert.deepEqual(preview.payload.splitConfig.userDirectExactDomains, ['only-host.direct.example']);
    assert.equal(preview.payload.splitConfig.confirmedScopeFingerprint, '');
    const conflict = preview.conflicts.find((c) => c.field === 'manualDomains');
    assert.ok(conflict, 'Restore preview must report the manual website rule conflict');
    assert.equal(conflict.currentValue, '直连 0（精确 0） / 代理 0（精确 0）');
    assert.equal(conflict.incomingValue, '直连 1（精确 1） / 代理 1（精确 1）');
  });
});
