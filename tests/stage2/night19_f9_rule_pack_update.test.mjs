// Night19 Batch 3 — Item 9: Standalone Routing Rule Pack Update (local verified import, diff preview,
// user confirmation, atomic replace, keep-old on failure, one-click rollback, honest unconfigured remote source).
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
const RULES_DIR = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'resources', 'rawfile', 'rules');

let tmpDir = '';
let RulePackMod;
let UpdateCoordMod;
let LocaleMod;

function transpileFile(relPath, targetRoot) {
  const raw = fs.readFileSync(path.join(ETS_ROOT, relPath), 'utf8');
  const stripped = stripTypeScriptTypes(raw, { mode: 'transform' });
  const rewritten = stripped.replace(
    /from\s+(['"])(\.[^'"]+)\1/g,
    (_m, q, rel) => `from ${q}${rel.endsWith('.mjs') ? rel : `${rel}.mjs`}${q}`
  );
  const outPath = path.join(targetRoot, relPath.replace(/\.ets$/, '.mjs'));
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, rewritten, 'utf8');
  return outPath;
}

const nodeHasher = {
  sha256Hex(contentUtf8) {
    return crypto.createHash('sha256').update(contentUtf8, 'utf8').digest('hex');
  }
};

function createMemStorage(failAfterWrites = -1) {
  const map = new Map();
  let writes = 0;
  return {
    map,
    getWriteCount: () => writes,
    setFailAfterWrites: (n) => { failAfterWrites = n; },
    readText: (key) => (map.has(key) ? map.get(key) : null),
    writeTextAtomic: (key, content) => {
      writes += 1;
      if (failAfterWrites >= 0 && writes > failAfterWrites) {
        return false;
      }
      map.set(key, content);
      return true;
    },
    deleteKey: (key) => map.delete(key),
    exists: (key) => map.has(key)
  };
}

function loadBundledBaseline() {
  return {
    manifestJson: fs.readFileSync(path.join(RULES_DIR, 'manifest.json'), 'utf8'),
    cnDomainsJson: fs.readFileSync(path.join(RULES_DIR, 'cn_domains.json'), 'utf8'),
    cnIpJson: fs.readFileSync(path.join(RULES_DIR, 'cn_ip.json'), 'utf8'),
    serviceGroupsJson: fs.readFileSync(path.join(RULES_DIR, 'service_groups.json'), 'utf8')
  };
}

function buildValidBundle({
  packVersion,
  suffixes = ['cn', 'baidu.com', 'qq.com'],
  fullDomains = ['www.baidu.com'],
  cidrs = ['1.2.4.0/24', '114.114.114.0/24', '2400:3200::/32'],
  serviceGroups = null,
  upstreams = [{ name: 'v2fly/domain-list-community', repository: 'https://github.com/v2fly/domain-list-community', commitSha: 'abc123', license: 'MIT', usage: 'cn' }],
  overrideSizeBytes = null,
  tamperFileSha = ''
}) {
  const cnDomainsJson = JSON.stringify({
    version: 3,
    rules: [{ domain: fullDomains, domain_suffix: suffixes }]
  });
  const cnIpJson = JSON.stringify({
    version: 3,
    rules: [{ ip_cidr: cidrs }]
  });
  const svcDoc = serviceGroups ?? {
    schemaVersion: 1,
    groups: [
      {
        id: 'ai',
        titleZh: 'AI 服务',
        titleEn: 'AI Services',
        services: [
          { id: 'openai_chatgpt', nameZh: 'ChatGPT', nameEn: 'ChatGPT', domains: ['openai.com', 'chatgpt.com'] },
          { id: 'anthropic_claude', nameZh: 'Claude', nameEn: 'Claude', domains: ['claude.ai', 'anthropic.com'] }
        ]
      }
    ]
  };
  const serviceGroupsJson = JSON.stringify(svcDoc);
  const ipv4Count = cidrs.filter((c) => !c.includes(':')).length;
  const ipv6Count = cidrs.filter((c) => c.includes(':')).length;
  const svcCount = svcDoc.groups.reduce((acc, g) => acc + g.services.length, 0);
  const manifest = {
    schemaVersion: 1,
    packVersion,
    builtAtUtc: '2026-12-19T12:00:00Z',
    singBoxRuleSetVersion: 3,
    upstreams,
    stats: {
      cnDomainSuffixCount: suffixes.length,
      cnDomainFullCount: fullDomains.length,
      cnIpv4CidrCount: ipv4Count,
      cnIpv6CidrCount: ipv6Count,
      serviceGroupCount: svcDoc.groups.length,
      serviceItemCount: svcCount
    },
    files: [
      {
        name: 'cn_domains.json',
        sizeBytes: overrideSizeBytes ?? Buffer.byteLength(cnDomainsJson, 'utf8'),
        sha256: tamperFileSha || nodeHasher.sha256Hex(cnDomainsJson)
      },
      {
        name: 'cn_ip.json',
        sizeBytes: Buffer.byteLength(cnIpJson, 'utf8'),
        sha256: nodeHasher.sha256Hex(cnIpJson)
      },
      {
        name: 'service_groups.json',
        sizeBytes: Buffer.byteLength(serviceGroupsJson, 'utf8'),
        sha256: nodeHasher.sha256Hex(serviceGroupsJson)
      }
    ]
  };
  return {
    manifestJson: JSON.stringify(manifest),
    cnDomainsJson,
    cnIpJson,
    serviceGroupsJson
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-night19-f9-'));
  const files = [
    'common/Sanitizer.ets',
    'common/ProbeModels.ets',
    'common/VpnConfigRules.ets',
    'common/SplitScopeFingerprint.ets',
    'core/FileStorageBackend.ets',
    'core/LocaleManager.ets',
    'core/SmartRoutingRules.ets',
    'core/RulePackManager.ets',
    'core/RulePackUpdateCoordinator.ets'
  ];
  for (const rel of files) {
    transpileFile(rel, tmpDir);
  }
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, `${rel}.mjs`)).href);
  RulePackMod = await load('core/RulePackManager');
  UpdateCoordMod = await load('core/RulePackUpdateCoordinator');
  LocaleMod = await load('core/LocaleManager');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Item 9: Standalone Routing Rule Pack Update (local verified import, diff preview, atomic replace & rollback)', () => {
  it('1. Keeps remote update source explicitly unconfigured (no fabricated URLs, no auto-network) and enforces local file guards', () => {
    const remote = UpdateCoordMod.RulePackUpdateCoordinator.getTrustedRemoteSourceStatus();
    assert.equal(remote.configured, false);
    assert.equal(remote.endpointUrl, '');
    assert.equal(remote.reasonCode, 'UNCONFIGURED_TRUSTED_SOURCE');
    assert.equal(UpdateCoordMod.RULE_PACK_TRUSTED_REMOTE_SOURCE_URL, '');

    // File extension checks
    assert.equal(UpdateCoordMod.RulePackUpdateCoordinator.isAllowedFileName('rules-2026.json'), true);
    assert.equal(UpdateCoordMod.RulePackUpdateCoordinator.isAllowedFileName('rules-2026.LFRULES'), true);
    assert.equal(UpdateCoordMod.RulePackUpdateCoordinator.isAllowedFileName('rules.zip'), false);
    assert.equal(UpdateCoordMod.RulePackUpdateCoordinator.isAllowedFileName('script.sh'), false);

    // Byte decoding safety: empty, NUL binary, invalid UTF-8, oversized > 4 MiB
    assert.equal(UpdateCoordMod.RulePackUpdateCoordinator.decodeFileBytes('a.json', 0, new Uint8Array()).errorCode, 'ERR_RULE_FILE_EMPTY');
    assert.equal(UpdateCoordMod.RulePackUpdateCoordinator.decodeFileBytes('a.json', 4, new Uint8Array([123, 0, 125])).errorCode, 'ERR_RULE_FILE_BINARY');
    assert.equal(UpdateCoordMod.RulePackUpdateCoordinator.decodeFileBytes('a.json', 2, new Uint8Array([0xff, 0xfe])).errorCode, 'ERR_RULE_FILE_ENCODING');
    assert.equal(
      UpdateCoordMod.RulePackUpdateCoordinator.decodeFileBytes('a.json', 5 * 1024 * 1024, new Uint8Array([123, 125])).errorCode,
      'ERR_RULE_FILE_TOO_LARGE'
    );

    // Zero network imports in both coordinator and file picker service
    const coordSrc = fs.readFileSync(path.join(ETS_ROOT, 'core/RulePackUpdateCoordinator.ets'), 'utf8');
    const svcSrc = fs.readFileSync(path.join(ETS_ROOT, 'services/RulePackImportFileService.ets'), 'utf8');
    assert.equal(coordSrc.includes('@kit.NetworkKit') || coordSrc.includes('http.createHttp'), false);
    assert.equal(svcSrc.includes('@kit.NetworkKit') || svcSrc.includes('http.createHttp'), false);
    assert.ok(svcSrc.includes('DocumentViewPicker') && svcSrc.includes('closeSync'));
  });

  it('2. Rejects tampered SHA-256, mismatched sizeBytes, bad format, and insecure http:// upstream without touching active rules', () => {
    const storage = createMemStorage();
    const v1 = buildValidBundle({ packVersion: '2026.12.18-r3' });
    const mgr = new RulePackMod.RulePackManager(storage, nodeHasher, '/sandbox/rules', v1);
    assert.equal(mgr.getStatus().activeVersion, '2026.12.18-r3');

    // Bad format
    const badFmt = UpdateCoordMod.RulePackUpdateCoordinator.inspectAndPreviewLocalPackage(
      JSON.stringify({ format: 'wrong-format' }),
      'bad.json',
      40,
      mgr,
      nodeHasher,
      [],
      false
    );
    assert.equal(badFmt.ok, false);
    assert.equal(badFmt.errorCode, 'ERR_RULE_PKG_FORMAT');

    // Tampered per-file SHA-256
    const badFileShaBundle = buildValidBundle({ packVersion: '2026.12.19-r1', tamperFileSha: '0'.repeat(64) });
    const badFilePkg = UpdateCoordMod.RulePackUpdateCoordinator.buildPackageJson(badFileShaBundle, 'local_file', nodeHasher);
    const rBadSha = UpdateCoordMod.RulePackUpdateCoordinator.inspectAndPreviewLocalPackage(
      badFilePkg, 'tampered.json', badFilePkg.length, mgr, nodeHasher, [], false
    );
    assert.equal(rBadSha.ok, false);
    assert.equal(rBadSha.errorCode, 'ERR_RULE_SHA256_MISMATCH');

    // Tampered whole-package bundleSha256
    const goodV2 = buildValidBundle({ packVersion: '2026.12.19-r1' });
    const parsedGood = JSON.parse(UpdateCoordMod.RulePackUpdateCoordinator.buildPackageJson(goodV2, 'local_file', nodeHasher));
    parsedGood.bundleSha256 = 'f'.repeat(64);
    const badOuterStr = JSON.stringify(parsedGood);
    const rBadOuter = UpdateCoordMod.RulePackUpdateCoordinator.inspectAndPreviewLocalPackage(
      badOuterStr, 'tampered_outer.json', badOuterStr.length, mgr, nodeHasher, [], false
    );
    assert.equal(rBadOuter.ok, false);
    assert.equal(rBadOuter.errorCode, 'ERR_RULE_BUNDLE_SHA256_MISMATCH');

    // Tampered declared sizeBytes
    const badSizeBundle = buildValidBundle({ packVersion: '2026.12.19-r1', overrideSizeBytes: 999999 });
    const badSizePkg = UpdateCoordMod.RulePackUpdateCoordinator.buildPackageJson(badSizeBundle, 'local_file', nodeHasher);
    const rBadSize = UpdateCoordMod.RulePackUpdateCoordinator.inspectAndPreviewLocalPackage(
      badSizePkg, 'bad_size.json', badSizePkg.length, mgr, nodeHasher, [], false
    );
    assert.equal(rBadSize.ok, false);
    assert.equal(rBadSize.errorCode, 'ERR_RULE_SIZE_MISMATCH');

    // Insecure http:// upstream repository URL
    const insecureUp = buildValidBundle({
      packVersion: '2026.12.19-r1',
      upstreams: [{ name: 'bad', repository: 'http://insecure.example/rules', commitSha: '1', license: 'MIT', usage: 'cn' }]
    });
    const insecurePkg = UpdateCoordMod.RulePackUpdateCoordinator.buildPackageJson(insecureUp, 'local_file', nodeHasher);
    const rInsecure = UpdateCoordMod.RulePackUpdateCoordinator.inspectAndPreviewLocalPackage(
      insecurePkg, 'insecure.json', insecurePkg.length, mgr, nodeHasher, [], false
    );
    assert.equal(rInsecure.ok, false);
    assert.equal(rInsecure.errorCode, 'ERR_RULE_UPSTREAM_INSECURE');

    // Active rule pack remains 100% unchanged!
    assert.equal(mgr.getStatus().activeVersion, '2026.12.18-r3');
    assert.deepEqual(mgr.getCnDomainSuffixes(), ['cn', 'baidu.com', 'qq.com']);
  });

  it('3. Produces accurate diff preview (upgrade/downgrade/removed services/active session) without mutating until user confirms, then atomically replaces and rolls back in one click', () => {
    const storage = createMemStorage();
    const v1 = buildValidBundle({
      packVersion: '2026.12.18-r3',
      suffixes: ['cn', 'baidu.com', 'qq.com'],
      fullDomains: ['www.baidu.com'],
      cidrs: ['1.2.4.0/24', '114.114.114.0/24', '2400:3200::/32']
    });
    const mgr = new RulePackMod.RulePackManager(storage, nodeHasher, '/sandbox/rules', v1);

    // Candidate v2: +2 suffixes ('taobao.com', 'jd.com'), -1 suffix ('qq.com'), +1 IPv4, +1 IPv6, removes 'anthropic_claude'
    const v2 = buildValidBundle({
      packVersion: '2026.12.19-r1',
      suffixes: ['cn', 'baidu.com', 'taobao.com', 'jd.com'],
      fullDomains: ['www.baidu.com', 'm.jd.com'],
      cidrs: ['1.2.4.0/24', '114.114.114.0/24', '223.5.5.0/24', '2400:3200::/32', '240e::/18'],
      serviceGroups: {
        schemaVersion: 1,
        groups: [
          {
            id: 'ai',
            titleZh: 'AI 服务',
            titleEn: 'AI Services',
            services: [
              { id: 'openai_chatgpt', nameZh: 'ChatGPT', nameEn: 'ChatGPT', domains: ['openai.com'] }
            ]
          }
        ]
      }
    });
    const pkgV2 = UpdateCoordMod.RulePackUpdateCoordinator.buildPackageJson(v2, 'local_verified_release', nodeHasher);

    const previewRes = UpdateCoordMod.RulePackUpdateCoordinator.inspectAndPreviewLocalPackage(
      pkgV2,
      'rules-2026.12.19-r1.lfrules',
      Buffer.byteLength(pkgV2, 'utf8'),
      mgr,
      nodeHasher,
      ['openai_chatgpt', 'anthropic_claude'],
      true
    );
    assert.equal(previewRes.ok, true);
    assert.ok(previewRes.preview);
    const pv = previewRes.preview;
    assert.equal(pv.currentVersion, '2026.12.18-r3');
    assert.equal(pv.candidateVersion, '2026.12.19-r1');
    assert.equal(pv.versionRelation, 'upgrade');
    assert.equal(pv.verifiedSha256, true);
    assert.equal(pv.requiresReconnectToApply, true);
    assert.deepEqual(pv.removedEnabledServiceIds, ['anthropic_claude']);
    assert.equal(pv.diff.cnDomainSuffixAdded, 2);
    assert.equal(pv.diff.cnDomainSuffixRemoved, 1);
    assert.equal(pv.diff.cnDomainFullAdded, 1);
    assert.equal(pv.diff.cnIpv4Added, 1);
    assert.equal(pv.diff.cnIpv6Added, 1);
    assert.equal(pv.diff.serviceItemRemoved, 1);

    // Preview MUST NOT mutate active pack before explicit confirmation!
    assert.equal(mgr.getStatus().activeVersion, '2026.12.18-r3');

    // Explicit user confirmation -> atomic replace + backup created!
    const applyRes = UpdateCoordMod.RulePackUpdateCoordinator.applyConfirmedPreview(mgr, pv);
    assert.equal(applyRes.ok, true);
    assert.equal(applyRes.activeVersion, '2026.12.19-r1');
    assert.equal(mgr.getStatus().activeVersion, '2026.12.19-r1');
    assert.equal(mgr.getStatus().hasRollbackBackup, true);
    assert.equal(mgr.getStatus().backupVersion, '2026.12.18-r3');
    assert.ok(mgr.getCnDomainSuffixes().includes('taobao.com'));

    // Downgrade preview check (v1 vs active v2)
    const pkgV1 = UpdateCoordMod.RulePackUpdateCoordinator.buildPackageJson(v1, 'local_file', nodeHasher);
    const downgradeRes = UpdateCoordMod.RulePackUpdateCoordinator.inspectAndPreviewLocalPackage(
      pkgV1, 'older.json', pkgV1.length, mgr, nodeHasher, [], false
    );
    assert.equal(downgradeRes.ok, true);
    assert.equal(downgradeRes.preview.versionRelation, 'downgrade');

    // One-click rollback -> returns cleanly to v1!
    const rbRes = mgr.rollbackToPrevious();
    assert.equal(rbRes.ok, true);
    assert.equal(rbRes.rolledBack, true);
    assert.equal(mgr.getStatus().activeVersion, '2026.12.18-r3');
    assert.deepEqual(mgr.getCnDomainSuffixes(), ['cn', 'baidu.com', 'qq.com']);
  });

  it('4. Preserves active rule pack on atomic write failure and reports rollback write failures honestly', () => {
    const storage = createMemStorage();
    const bundled = loadBundledBaseline();
    const mgr = new RulePackMod.RulePackManager(storage, nodeHasher, '/sandbox/rules', bundled);
    const baseVer = mgr.getStatus().activeVersion;

    const vNext = buildValidBundle({ packVersion: '2027.01.01-r1' });
    const pkgNext = UpdateCoordMod.RulePackUpdateCoordinator.buildPackageJson(vNext, 'local_file', nodeHasher);
    const pvRes = UpdateCoordMod.RulePackUpdateCoordinator.inspectAndPreviewLocalPackage(
      pkgNext, 'next.json', pkgNext.length, mgr, nodeHasher, [], false
    );
    assert.equal(pvRes.ok, true);

    // Inject write failure mid-staging (fail on 3rd staged file write) AND on atomic pointer write
    const beforeWrites = storage.getWriteCount();
    storage.setFailAfterWrites(beforeWrites + 2);
    const failApply = UpdateCoordMod.RulePackUpdateCoordinator.applyConfirmedPreview(mgr, pvRes.preview);
    assert.equal(failApply.ok, false);
    assert.equal(failApply.errorCode, 'ERR_RULE_WRITE_FAILED');
    assert.equal(mgr.getStatus().activeVersion, baseVer, 'failed staging must keep previous active pack in memory');

    const beforePtrWrites = storage.getWriteCount();
    storage.setFailAfterWrites(beforePtrWrites + 4);
    const failPtrApply = UpdateCoordMod.RulePackUpdateCoordinator.applyConfirmedPreview(mgr, pvRes.preview);
    assert.equal(failPtrApply.ok, false);
    assert.equal(failPtrApply.errorCode, 'ERR_RULE_WRITE_FAILED');
    assert.equal(mgr.getStatus().activeVersion, baseVer, 'failed pointer commit must keep previous active pack intact');

    // Re-enable writes, apply succeeds, then fail storage during rollbackToPrevious -> must report ok=false!
    storage.setFailAfterWrites(-1);
    const okApply = UpdateCoordMod.RulePackUpdateCoordinator.applyConfirmedPreview(mgr, pvRes.preview);
    assert.equal(okApply.ok, true);
    assert.equal(mgr.getStatus().activeVersion, '2027.01.01-r1');

    storage.setFailAfterWrites(storage.getWriteCount()); // fail immediately
    const failRb = mgr.rollbackToPrevious();
    assert.equal(failRb.ok, false);
    assert.equal(failRb.errorCode, 'ERR_RULE_ROLLBACK_WRITE_FAILED');
    assert.equal(mgr.getStatus().activeVersion, '2027.01.01-r1');

    // Verify 3-locale strings & ArkUI/Index wiring exist
    for (const loc of ['zh-Hans', 'zh-Hant', 'en']) {
      const b = LocaleMod.LocaleManager.getBundle(loc);
      assert.ok(b.rulePackRemoteUnconfigured.length > 10);
      assert.ok(b.rulePackImportLocalBtn.length > 0);
      assert.ok(b.rulePackPreviewConfirmBtn.length > 0);
    }
    const splitUi = fs.readFileSync(path.join(ETS_ROOT, 'ui/SplitTunnelTabView.ets'), 'utf8');
    const idxSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages/Index.ets'), 'utf8');
    assert.ok(splitUi.includes('onImportLocalRulePack') && splitUi.includes('pendingRulePackPreview'));
    assert.ok(idxSrc.includes('handleImportLocalRulePack') && idxSrc.includes('handleConfirmRulePackUpdate') && idxSrc.includes('setServiceGroupsDocument'));
  });

  function withCnChange(field, edit) {
    const candidate = loadBundledBaseline();
    const doc = JSON.parse(candidate[field]);
    edit(doc.rules);
    candidate[field] = JSON.stringify(doc);
    const manifest = JSON.parse(candidate.manifestJson);
    manifest.packVersion = '2030.01.01-r1';
    const entry = manifest.files.find(f => f.name === (field === 'cnIpJson' ? 'cn_ip.json' : 'cn_domains.json'));
    entry.sizeBytes = Buffer.byteLength(candidate[field]);
    entry.sha256 = nodeHasher.sha256Hex(candidate[field]);
    candidate.manifestJson = JSON.stringify(manifest);
    return candidate;
  }

  for (const [label, field, edit] of [
    ['second domain row', 'cnDomainsJson', rows => rows.push({ domain: ['extra.example'] })],
    ['second IP row', 'cnIpJson', rows => rows.push({ ip_cidr: ['192.0.2.0/24'] })],
    ['unpreviewed wildcard', 'cnDomainsJson', rows => { rows[0].domain_keyword = ['extra']; }],
    ['inverted IP selector', 'cnIpJson', rows => { rows[0].invert = true; }],
    ['non-array exact hosts', 'cnDomainsJson', rows => { rows[0].domain = 'extra.example'; }]
  ]) {
    it('local imports must refuse conditions absent from preview before writing — ' + label, () => {
      const storage = createMemStorage();
      const mgr = new RulePackMod.RulePackManager(storage, nodeHasher, '/memory', loadBundledBaseline());
      const before = mgr.getStatus().activeVersion;
      const writes = storage.getWriteCount();
      const candidate = withCnChange(field, edit);
      const pkg = UpdateCoordMod.RulePackUpdateCoordinator.buildPackageJson(candidate, 'local_verified_release', nodeHasher);
      const check = UpdateCoordMod.RulePackUpdateCoordinator.inspectAndPreviewLocalPackage(
        pkg, 'rules.lfrules', Buffer.byteLength(pkg), mgr, nodeHasher, [], false);
      assert.equal(check.ok, false);
      assert.equal(check.errorCode, 'ERR_RULE_LAYOUT');
      assert.equal(mgr.applyVerifiedUpdate(candidate).ok, false);
      assert.equal(storage.getWriteCount(), writes);
      assert.equal(mgr.getStatus().activeVersion, before);
    });
  }

  it('explicit default type and non-inverted lists remain valid for preview and import', () => {
    const mgr = new RulePackMod.RulePackManager(createMemStorage(), nodeHasher, '/memory', loadBundledBaseline());
    const candidate = withCnChange('cnDomainsJson', rows => {
      rows[0].type = 'default';
      rows[0].invert = false;
      rows[0].domain.push('extra.example');
    });
    const pkg = UpdateCoordMod.RulePackUpdateCoordinator.buildPackageJson(candidate, 'local_verified_release', nodeHasher);
    const check = UpdateCoordMod.RulePackUpdateCoordinator.inspectAndPreviewLocalPackage(
      pkg, 'rules.lfrules', Buffer.byteLength(pkg), mgr, nodeHasher, [], false);
    assert.equal(check.ok, true);
    assert.equal(check.preview.diff.cnDomainFullAdded, 1);
    assert.equal(UpdateCoordMod.RulePackUpdateCoordinator.applyConfirmedPreview(mgr, check.preview).ok, true);
    assert.ok(mgr.getCnFullDomains().includes('extra.example'));
  });

  it('a previously activated pack remains readable and can be replaced then rolled back', () => {
    const storage = createMemStorage();
    const legacy = withCnChange('cnIpJson', rows => rows.push({ ip_cidr: ['192.0.2.0/24'] }));
    storage.map.set('rules_active_manifest.json', legacy.manifestJson);
    storage.map.set('rules_active_cn_domains.json', legacy.cnDomainsJson);
    storage.map.set('rules_active_cn_ip.json', legacy.cnIpJson);
    storage.map.set('rules_active_service_groups.json', legacy.serviceGroupsJson);
    const open = () => new RulePackMod.RulePackManager(storage, nodeHasher, '/memory', loadBundledBaseline());
    assert.equal(open().getStatus().activeVersion, '2030.01.01-r1');
    const mgr = open();
    assert.equal(mgr.getStatus().activeVersion, '2030.01.01-r1');
    assert.equal(mgr.applyVerifiedUpdate(loadBundledBaseline()).ok, true);
    assert.equal(mgr.rollbackToPrevious().ok, true);
    assert.equal(open().getStatus().activeVersion, '2030.01.01-r1');
  });
});
