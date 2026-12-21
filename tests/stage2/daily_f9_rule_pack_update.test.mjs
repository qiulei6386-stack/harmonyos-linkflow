// Daily feature 9: update the routing rule pack on its own, without an app upgrade.
// - Check, preview and roll back on the split page; the applied pack goes through RulePackManager and
//   the real loading chain (split store service groups, sing-box rule-set paths on the next connect).
// - Trusted local packs and user-configured trusted update sources only: the publisher signature over
//   the manifest is checked against a key the user added; the hashes inside a pack only prove the files
//   match that pack, never who made it.
// - Version, compatibility, size and content are checked; without a trusted publisher nothing is
//   imported and no online service is assumed.
// - Atomic apply (old rules kept on failure), only while no session runs, effective on the next
//   connect; services the user relies on are protected; nothing in a pack is ever requested.
// Synthetic keys generated in the test, the bundled rule files as content, in-memory storage only.
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');
const RULES_DIR = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'resources', 'rawfile', 'rules');

let tmpDir = '';
let UpdMod;
let RpmMod;
let LocaleMod;
let ProbeModels;
let bundled;

function transpileClosure(entryRel, outRoot, done) {
  const queue = [entryRel];
  while (queue.length > 0) {
    const rel = queue.pop();
    if (done.has(rel)) {
      continue;
    }
    done.add(rel);
    const raw = fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
    const stripped = stripTypeScriptTypes(raw, { mode: 'transform' });
    const rewritten = stripped.replace(/from\s+(['"])(\.[^'"]+)\1/g, (_m, q, spec) => {
      queue.push(`${path.posix.normalize(path.posix.join(path.posix.dirname(rel), spec))}.ets`);
      return `from ${q}${spec}.mjs${q}`;
    });
    const outPath = path.join(outRoot, rel.replace(/\.ets$/, '.mjs'));
    fs.mkdirSync(path.dirname(outPath), { recursive: true });
    fs.writeFileSync(outPath, rewritten, 'utf8');
  }
}

function readEts(rel) {
  return fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
}

function sliceBetween(src, startNeedle, endNeedle) {
  const start = src.indexOf(startNeedle);
  assert.ok(start >= 0, startNeedle);
  const end = src.indexOf(endNeedle, start + startNeedle.length);
  assert.ok(end > start, endNeedle);
  return src.slice(start, end);
}

class MemoryStorage {
  constructor() {
    this.map = new Map();
    this.failWrites = false;
    this.failAfterWrites = -1;
    this.writes = [];
  }
  readText(key) {
    return this.map.has(key) ? this.map.get(key) : null;
  }
  writeTextAtomic(key, value) {
    if (this.failWrites) {
      return false;
    }
    if (this.failAfterWrites >= 0 && this.writes.length >= this.failAfterWrites) {
      return false;
    }
    this.writes.push(key);
    this.map.set(key, value);
    return true;
  }
  deleteKey(key) {
    this.map.delete(key);
    return true;
  }
}

const nodeHasher = {
  sha256Hex: (s) => crypto.createHash('sha256').update(s, 'utf8').digest('hex')
};

const nodeVerifier = {
  calls: 0,
  async verify(algorithm, publicKeyBase64, payloadUtf8, signatureBase64) {
    this.calls += 1;
    const key = crypto.createPublicKey({ key: Buffer.from(publicKeyBase64, 'base64'), format: 'der', type: 'spki' });
    const payload = Buffer.from(payloadUtf8, 'utf8');
    const sig = Buffer.from(signatureBase64, 'base64');
    if (algorithm === 'ed25519') {
      return crypto.verify(null, payload, key, sig);
    }
    return crypto.verify('sha256', payload, { key, dsaEncoding: 'der' }, sig);
  }
};

function makeKeys(alg = 'ed25519') {
  const pair = alg === 'ed25519'
    ? crypto.generateKeyPairSync('ed25519')
    : crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' });
  return {
    alg,
    privateKey: pair.privateKey,
    pubB64: pair.publicKey.export({ type: 'spki', format: 'der' }).toString('base64')
  };
}

function publisherFor(keys, name = 'Test publisher') {
  return {
    keyId: UpdMod.RulePackTrustStore.computeKeyId(nodeHasher, keys.pubB64),
    name,
    algorithm: keys.alg,
    publicKeyBase64: keys.pubB64,
    updateUrl: '',
    addedAtMs: 1
  };
}

function signManifest(keys, manifestText) {
  const payload = Buffer.from(UpdMod.RULE_PACK_SIGNED_PREFIX + manifestText, 'utf8');
  const sig = keys.alg === 'ed25519'
    ? crypto.sign(null, payload, keys.privateKey)
    : crypto.sign('sha256', payload, { key: keys.privateKey, dsaEncoding: 'der' });
  return sig.toString('base64');
}

function buildManifest(files, version, extra = {}) {
  const base = JSON.parse(bundled.manifestJson);
  base.packVersion = version;
  base.files = [
    ['cn_domains.json', files.cnDomainsJson],
    ['cn_ip.json', files.cnIpJson],
    ['service_groups.json', files.serviceGroupsJson]
  ].map(([name, text]) => ({ name, sizeBytes: Buffer.byteLength(text, 'utf8'), sha256: nodeHasher.sha256Hex(text) }));
  return JSON.stringify({ ...base, ...extra }, null, 2);
}

function buildEnvelope(opts) {
  const files = opts.files ?? {
    cnDomainsJson: bundled.cnDomainsJson,
    cnIpJson: bundled.cnIpJson,
    serviceGroupsJson: bundled.serviceGroupsJson
  };
  const manifest = opts.manifest ?? buildManifest(files, opts.version ?? '2026.12.20-r1', opts.manifestExtra ?? {});
  const signedManifest = opts.signManifestText ?? manifest;
  const keys = opts.keys;
  const env = {
    kind: opts.kind ?? UpdMod.RULE_PACK_ENVELOPE_KIND,
    formatVersion: opts.formatVersion ?? UpdMod.RULE_PACK_ENVELOPE_FORMAT,
    manifest: opts.tamperManifest ? manifest.replace('"builtAtUtc"', '"builtAtUtc" ') : manifest,
    files: [
      { name: 'cn_domains.json', content: opts.tamperDomains ? `${files.cnDomainsJson} ` : files.cnDomainsJson },
      { name: 'cn_ip.json', content: files.cnIpJson },
      { name: 'service_groups.json', content: files.serviceGroupsJson }
    ],
    signature: {
      algorithm: opts.sigAlgorithm ?? keys.alg,
      keyId: opts.keyId ?? UpdMod.RulePackTrustStore.computeKeyId(nodeHasher, keys.pubB64),
      value: signManifest(opts.signWith ?? keys, signedManifest)
    }
  };
  return JSON.stringify(env);
}

function freshManager() {
  const storage = new MemoryStorage();
  const mgr = new RpmMod.RulePackManager(storage, nodeHasher, '/sandbox/files', bundled);
  storage.writes = [];
  return { storage, mgr };
}

function ctxFor(mgr, publishers, extra = {}) {
  return {
    publishers,
    verifier: nodeVerifier,
    activeVersion: mgr.getStatus().activeVersion,
    activeCnFull: mgr.getCnFullDomains(),
    activeCnSuffixes: mgr.getCnDomainSuffixes(),
    activeCnCidrs: mgr.getCnIpCidrs(),
    activeServices: mgr.getServiceGroups(),
    protectedServiceIds: [],
    structureCheck: (b) => mgr.validateBundle(b),
    ...extra
  };
}

async function check(mgr, text, publishers, extra = {}) {
  return UpdMod.RulePackUpdate.checkPackText(text, Buffer.byteLength(text, 'utf8'), 'pack.json', ctxFor(mgr, publishers, extra));
}

function withDomains(mutator) {
  const doc = JSON.parse(bundled.cnDomainsJson);
  mutator(doc);
  return JSON.stringify(doc);
}

function withIps(mutator) {
  const doc = JSON.parse(bundled.cnIpJson);
  mutator(doc);
  return JSON.stringify(doc);
}

function withServices(mutator) {
  const doc = JSON.parse(bundled.serviceGroupsJson);
  mutator(doc);
  return JSON.stringify(doc, null, 2);
}

function filesWith(patch) {
  return {
    cnDomainsJson: bundled.cnDomainsJson,
    cnIpJson: bundled.cnIpJson,
    serviceGroupsJson: bundled.serviceGroupsJson,
    ...patch
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-daily-f9-'));
  const done = new Set();
  transpileClosure('core/RulePackUpdate.ets', tmpDir, done);
  transpileClosure('core/RulePackManager.ets', tmpDir, done);
  transpileClosure('core/LocaleManager.ets', tmpDir, done);
  transpileClosure('common/ProbeModels.ets', tmpDir, done);
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  UpdMod = await load('core/RulePackUpdate.mjs');
  RpmMod = await load('core/RulePackManager.mjs');
  LocaleMod = await load('core/LocaleManager.mjs');
  ProbeModels = await load('common/ProbeModels.mjs');
  bundled = {
    manifestJson: fs.readFileSync(path.join(RULES_DIR, 'manifest.json'), 'utf8'),
    cnDomainsJson: fs.readFileSync(path.join(RULES_DIR, 'cn_domains.json'), 'utf8'),
    cnIpJson: fs.readFileSync(path.join(RULES_DIR, 'cn_ip.json'), 'utf8'),
    serviceGroupsJson: fs.readFileSync(path.join(RULES_DIR, 'service_groups.json'), 'utf8')
  };
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Daily feature 9: independent rule pack update', () => {
  it('a pack whose files match its own hashes is refused unless a trusted publisher signed it', async () => {
    const { storage, mgr } = freshManager();
    const keys = makeKeys('ed25519');
    const other = makeKeys('ed25519');
    const good = buildEnvelope({ keys });

    const noTrust = await check(mgr, good, []);
    assert.equal(noTrust.ok, false);
    assert.equal(noTrust.errorCode, 'ERR_PACK_NO_TRUSTED_PUBLISHER');
    assert.equal(noTrust.bundle, null);

    const unknown = await check(mgr, good, [publisherFor(other)]);
    assert.equal(unknown.errorCode, 'ERR_PACK_UNKNOWN_PUBLISHER');

    // Claims the trusted key ID but was signed with another key.
    const forged = buildEnvelope({ keys, signWith: other });
    assert.equal((await check(mgr, forged, [publisherFor(keys)])).errorCode, 'ERR_PACK_SIGNATURE');
    // The manifest changed after signing.
    const tamperedManifest = buildEnvelope({ keys, tamperManifest: true });
    assert.equal((await check(mgr, tamperedManifest, [publisherFor(keys)])).errorCode, 'ERR_PACK_SIGNATURE');
    // Signed manifest, but a file no longer matches its hash.
    const tamperedFile = buildEnvelope({ keys, tamperDomains: true });
    const integrity = await check(mgr, tamperedFile, [publisherFor(keys)]);
    assert.equal(integrity.errorCode, 'ERR_PACK_INTEGRITY');
    assert.equal(integrity.detailCode, 'ERR_RULE_SHA256_MISMATCH');
    // The algorithm the pack claims must be the publisher's.
    const wrongAlg = buildEnvelope({ keys, sigAlgorithm: 'ecdsa-p256-sha256' });
    assert.equal((await check(mgr, wrongAlg, [publisherFor(keys)])).errorCode, 'ERR_PACK_SIGNATURE');

    const throwing = { async verify() { throw new Error('no crypto'); } };
    assert.equal(
      (await check(mgr, good, [publisherFor(keys)], { verifier: throwing })).errorCode,
      'ERR_PACK_VERIFY_UNAVAILABLE'
    );

    const ok = await check(mgr, good, [publisherFor(keys, '示例发布者')]);
    assert.equal(ok.ok, true, ok.errorCode);
    assert.equal(ok.publisherName, '示例发布者');
    assert.equal(ok.candidateVersion, '2026.12.20-r1');
    assert.equal(ok.activeVersion, '2026.12.18-r3');
    assert.notEqual(ok.bundle, null);

    // P-256 publishers work the same way.
    const p256 = makeKeys('ecdsa-p256-sha256');
    const p256Pack = buildEnvelope({ keys: p256 });
    assert.equal((await check(mgr, p256Pack, [publisherFor(p256)])).ok, true);

    assert.deepEqual(storage.writes, [], 'checking never writes anything');
  });

  it('version, compatibility, format and size are checked before anything is written', async () => {
    const { storage, mgr } = freshManager();
    const keys = makeKeys();
    const pubs = [publisherFor(keys)];
    assert.equal((await check(mgr, buildEnvelope({ keys, version: '2026.12.18-r3' }), pubs)).errorCode, 'ERR_PACK_SAME_VERSION');
    assert.equal((await check(mgr, buildEnvelope({ keys, version: '2026.12.17-r9' }), pubs)).errorCode, 'ERR_PACK_NOT_NEWER');
    assert.equal(
      (await check(mgr, buildEnvelope({ keys, manifestExtra: { minEngineVersion: UpdMod.RULE_ENGINE_VERSION + 1 } }), pubs)).errorCode,
      'ERR_PACK_INCOMPATIBLE'
    );
    assert.equal((await check(mgr, buildEnvelope({ keys, manifestExtra: { schemaVersion: 2 } }), pubs)).errorCode, 'ERR_PACK_INCOMPATIBLE');
    assert.equal((await check(mgr, buildEnvelope({ keys, manifestExtra: { singBoxRuleSetVersion: 4 } }), pubs)).errorCode, 'ERR_PACK_INCOMPATIBLE');
    assert.equal((await check(mgr, buildEnvelope({ keys, kind: 'something-else' }), pubs)).errorCode, 'ERR_PACK_FORMAT');
    assert.equal((await check(mgr, buildEnvelope({ keys, formatVersion: 2 }), pubs)).errorCode, 'ERR_PACK_FORMAT');
    assert.equal((await check(mgr, '{"kind":', pubs)).errorCode, 'ERR_PACK_NOT_JSON');
    assert.equal((await check(mgr, '   ', pubs)).errorCode, 'ERR_PACK_EMPTY');

    const huge = buildEnvelope({ keys });
    const tooLarge = await UpdMod.RulePackUpdate.checkPackText(huge, UpdMod.RULE_PACK_MAX_BYTES + 1, 'x', ctxFor(mgr, pubs));
    assert.equal(tooLarge.errorCode, 'ERR_PACK_TOO_LARGE');

    const bigFile = withDomains((d) => {
      d.rules[0].domain_suffix = d.rules[0].domain_suffix.concat(
        Array.from({ length: 90000 }, (_v, i) => `pad${i}.cn`)
      );
    });
    assert.ok(Buffer.byteLength(bigFile, 'utf8') > UpdMod.RULE_PACK_MAX_FILE_BYTES);
    const fileTooLarge = await check(mgr, buildEnvelope({ keys, files: filesWith({ cnDomainsJson: bigFile }) }), pubs);
    assert.equal(fileTooLarge.errorCode, 'ERR_PACK_FILE_TOO_LARGE');

    assert.deepEqual(storage.writes, []);
  });

  it('content checks refuse malformed rules and rules broad enough to send everything direct', async () => {
    const { mgr } = freshManager();
    const keys = makeKeys();
    const pubs = [publisherFor(keys)];
    const cases = [
      ['broad_cidr', filesWith({ cnIpJson: withIps((d) => { d.rules[0].ip_cidr.push('0.0.0.0/0'); }) })],
      ['broad_cidr', filesWith({ cnIpJson: withIps((d) => { d.rules[0].ip_cidr.push('2000::/3'); }) })],
      ['bad_cidr', filesWith({ cnIpJson: withIps((d) => { d.rules[0].ip_cidr.push('1.2.3.4/40'); }) })],
      ['bad_cidr', filesWith({ cnIpJson: withIps((d) => { d.rules[0].ip_cidr.push('300.1.1.0/24'); }) })],
      ['broad_suffix', filesWith({ cnDomainsJson: withDomains((d) => { d.rules[0].domain_suffix.push('com'); }) })],
      ['bad_domain', filesWith({ cnDomainsJson: withDomains((d) => { d.rules[0].domain_suffix.push('exa mple.cn'); }) })],
      ['bad_domain', filesWith({ cnDomainsJson: withDomains((d) => { d.rules[0].domain_suffix.push('https://x.cn/a'); }) })],
      ['duplicate_service', filesWith({ serviceGroupsJson: withServices((d) => { d.groups[1].services.push({ ...d.groups[0].services[0] }); }) })],
      ['broad_suffix', filesWith({ serviceGroupsJson: withServices((d) => { d.groups[0].services[0].domainSuffixes.push('net'); }) })],
      // A second rule entry would be read by sing-box but not by the route predictor.
      ['rules_layout', filesWith({ cnDomainsJson: withDomains((d) => { d.rules[0].domain_keyword = ['extra']; }) })],
      ['rules_layout', filesWith({ cnIpJson: withIps((d) => { d.rules[0].invert = true; }) })],
      ['rules_layout', filesWith({ cnIpJson: withIps((d) => { d.rules.push({ ip_cidr: ['1.0.1.0/24'] }); }) })]
    ];
    for (const [detail, files] of cases) {
      const res = await check(mgr, buildEnvelope({ keys, files }), pubs);
      assert.equal(res.errorCode, 'ERR_PACK_CONTENT', detail);
      assert.equal(res.detailCode, detail);
    }

    const many = withDomains((d) => {
      d.rules[0].domain_suffix = Array.from({ length: UpdMod.RULE_PACK_MAX_DOMAIN_RULES + 1 }, (_v, i) => `m${i}.cn`);
      d.rules[0].domain = [];
    });
    const tooMany = await check(mgr, buildEnvelope({ keys, files: filesWith({ cnDomainsJson: many }) }), pubs);
    assert.equal(tooMany.errorCode, 'ERR_PACK_TOO_MANY_RULES');

    // Links inside a pack (e.g. upstream repositories) are only text: the check has no way to request them.
    const src = readEts('core/RulePackUpdate.ets');
    assert.ok(!src.includes('@kit'), 'pure logic');
    assert.ok(!/\bhttp\.|fetch\(|createHttp/.test(src), 'no request API in the checker');
  });

  it('services the user relies on are protected, and the preview shows what changes', async () => {
    const { mgr } = freshManager();
    const keys = makeKeys();
    const pubs = [publisherFor(keys)];
    const svcDoc = JSON.parse(bundled.serviceGroupsJson);
    const victim = svcDoc.groups[0].services[0];
    const removed = withServices((d) => { d.groups[0].services = d.groups[0].services.slice(1); });
    const blocked = await check(mgr, buildEnvelope({ keys, files: filesWith({ serviceGroupsJson: removed }) }), pubs, {
      protectedServiceIds: [victim.id]
    });
    assert.equal(blocked.errorCode, 'ERR_PACK_REMOVES_SERVICE');
    assert.deepEqual(blocked.removedProtectedServices, [victim.titleZh]);

    const ids = UpdMod.RulePackUpdate.collectProtectedServiceIds(['b', 'a'], ['c', 'a'], ['d', '']);
    assert.deepEqual(ids, ['a', 'b', 'c', 'd']);

    // Not in use: the same pack can be previewed, and the diff is counted.
    const changedDomains = withDomains((d) => {
      d.rules[0].domain_suffix = d.rules[0].domain_suffix.slice(2).concat(['newsite1.cn', 'newsite2.cn', 'newsite3.cn']);
    });
    const changedIps = withIps((d) => { d.rules[0].ip_cidr = d.rules[0].ip_cidr.slice(1).concat(['203.0.113.0/24']); });
    const preview = await check(
      mgr,
      buildEnvelope({ keys, files: filesWith({ cnDomainsJson: changedDomains, cnIpJson: changedIps, serviceGroupsJson: removed }) }),
      pubs
    );
    assert.equal(preview.ok, true, preview.errorCode);
    const before = JSON.parse(bundled.cnDomainsJson).rules[0];
    const total = before.domain_suffix.length + (before.domain ?? []).length;
    assert.equal(preview.diff.domainRulesBefore, total);
    assert.equal(preview.diff.domainRulesAfter, total + 1);
    assert.equal(preview.diff.domainAdded, 3);
    assert.equal(preview.diff.domainRemoved, 2);
    assert.equal(preview.diff.cidrAdded, 1);
    assert.equal(preview.diff.cidrRemoved, 1);
    assert.deepEqual(preview.diff.servicesRemoved, [victim.titleZh]);
    assert.deepEqual(preview.diff.servicesAdded, []);

    // The service was unbound when previewed, but was enabled or pinned before confirmation.
    const newlyProtected = UpdMod.RulePackUpdate.applyPreview(preview, mgr, false, pubs, [victim.id]);
    assert.equal(newlyProtected.errorCode, 'ERR_PACK_STALE_PREVIEW');
    assert.equal(mgr.getStatus().activeVersion, '2026.12.18-r3');

    for (const pref of ['zh-Hans', 'zh-Hant', 'en']) {
      const b = LocaleMod.LocaleManager.getBundle(pref);
      const lines = UpdMod.RulePackUpdate.describePreview(preview, b);
      assert.ok(lines.length >= 5, pref);
      for (const line of lines) {
        assert.ok(!line.includes('{'), line);
      }
      assert.ok(lines.some((l) => l.includes('2026.12.20-r1')));
      assert.ok(lines.includes(b.rulePackPreviewKeeps));
      assert.ok(lines.includes(b.rulePackPreviewEffect));
    }
  });

  it('apply is atomic, needs the session stopped, keeps the old rules on failure and can be rolled back', async () => {
    const keys = makeKeys();
    const pubs = [publisherFor(keys)];
    const newer = buildEnvelope({
      keys,
      version: '2026.12.20-r2',
      files: filesWith({ cnDomainsJson: withDomains((d) => { d.rules[0].domain_suffix.push('newsite9.cn'); }) })
    });

    const a = freshManager();
    const preview = await check(a.mgr, newer, pubs);
    assert.equal(preview.ok, true);

    const whileConnected = UpdMod.RulePackUpdate.applyPreview(preview, a.mgr, true, pubs, []);
    assert.equal(whileConnected.ok, false);
    assert.equal(whileConnected.errorCode, 'ERR_PACK_SESSION_ACTIVE');
    assert.deepEqual(a.storage.writes, []);
    assert.equal(UpdMod.RulePackUpdate.gateRuleReplacement(true), 'ERR_PACK_SESSION_ACTIVE');
    assert.equal(UpdMod.RulePackUpdate.gateRuleReplacement(false), '');

    const none = UpdMod.RulePackUpdate.applyPreview(null, a.mgr, false, pubs, []);
    assert.equal(none.errorCode, 'ERR_PACK_NO_PREVIEW');
    const failedPreview = await check(a.mgr, newer, []);
    assert.equal(UpdMod.RulePackUpdate.applyPreview(failedPreview, a.mgr, false, pubs, []).errorCode, 'ERR_PACK_NO_PREVIEW');

    const revoked = UpdMod.RulePackUpdate.applyPreview(preview, a.mgr, false, [], []);
    assert.equal(revoked.errorCode, 'ERR_PACK_STALE_PREVIEW');
    assert.deepEqual(a.storage.writes, []);

    const oldSlot = a.mgr.getActiveSlotGeneration();
    const stillPresent = JSON.parse(bundled.serviceGroupsJson).groups[0].services[0].id;
    const applied = UpdMod.RulePackUpdate.applyPreview(preview, a.mgr, false, pubs, [stillPresent]);
    assert.equal(applied.ok, true, applied.errorCode);
    assert.equal(applied.activeVersion, '2026.12.20-r2');
    assert.equal(a.storage.writes.length, 5);
    assert.equal(a.storage.writes[4], 'rules_pack_pointer_v1.json');
    assert.equal(a.mgr.getBackupSlotGeneration(), oldSlot);
    assert.notEqual(a.mgr.getActiveSlotGeneration(), oldSlot);
    assert.equal(a.mgr.getStatus().activeVersion, '2026.12.20-r2');
    assert.equal(a.mgr.getStatus().backupVersion, '2026.12.18-r3');
    assert.ok(a.mgr.getActiveCnDomainsPath().length > 0, 'the next connect reads the verified active files');
    assert.ok(a.storage.writes.every((k) => k.startsWith('rules_')), 'only rule files are written');

    // A preview taken before another change is stale.
    const stale = UpdMod.RulePackUpdate.applyPreview(preview, a.mgr, false, pubs, []);
    assert.equal(stale.errorCode, 'ERR_PACK_STALE_PREVIEW');

    const rb = a.mgr.rollbackToPrevious();
    assert.equal(rb.ok, true);
    assert.equal(a.mgr.getStatus().activeVersion, '2026.12.18-r3');

    // Inject a failure before each staged file and before the final atomic pointer switch.
    for (let written = 0; written < 5; written++) {
      const b = freshManager();
      const p2 = await check(b.mgr, newer, pubs);
      const oldFiles = new Map(b.storage.map);
      b.storage.failAfterWrites = written;
      const cut = UpdMod.RulePackUpdate.applyPreview(p2, b.mgr, false, pubs, []);
      assert.equal(cut.ok, false);
      assert.equal(cut.errorCode, 'ERR_PACK_APPLY_FAILED');
      assert.equal(cut.detailCode, 'ERR_RULE_WRITE_FAILED');
      assert.equal(b.storage.writes.length, written);
      assert.deepEqual(b.storage.map, oldFiles);
      assert.equal(b.mgr.getStatus().activeVersion, '2026.12.18-r3');
      b.storage.failAfterWrites = -1;
      const restarted = new RpmMod.RulePackManager(b.storage, nodeHasher, '/sandbox/files', bundled);
      assert.equal(restarted.getStatus().activeVersion, '2026.12.18-r3');
      assert.equal(restarted.getStatus().verifiedSha256, true);
      assert.ok(!restarted.getCnDomainSuffixes().includes('newsite9.cn'), 'the half-written new file is not used');
    }
  });

  it('trusted publishers are validated, persisted and removable; update addresses are https only', () => {
    const storage = new MemoryStorage();
    const store = new UpdMod.RulePackTrustStore(storage, nodeHasher);
    assert.deepEqual(store.load(), []);
    const keys = makeKeys('ed25519');
    const p256 = makeKeys('ecdsa-p256-sha256');

    assert.equal(store.addPublisher('', 'ed25519', keys.pubB64, '', 1).errorCode, 'ERR_TRUST_NAME');
    assert.equal(store.addPublisher('x'.repeat(41), 'ed25519', keys.pubB64, '', 1).errorCode, 'ERR_TRUST_NAME');
    assert.equal(store.addPublisher('A', 'rsa', keys.pubB64, '', 1).errorCode, 'ERR_TRUST_ALGORITHM');
    assert.equal(store.addPublisher('A', 'ed25519', 'not base64!', '', 1).errorCode, 'ERR_TRUST_KEY');
    assert.equal(store.addPublisher('A', 'ed25519', p256.pubB64, '', 1).errorCode, 'ERR_TRUST_KEY', 'P-256 key under Ed25519');
    assert.equal(store.addPublisher('A', 'ed25519', keys.pubB64, 'http://rules.example.invalid/p.json', 1).errorCode, 'ERR_TRUST_URL');
    assert.equal(store.addPublisher('A', 'ed25519', keys.pubB64, 'https://u:p@rules.example.invalid/p.json', 1).errorCode, 'ERR_TRUST_URL');

    const added = store.addPublisher(' 示例 ', 'ed25519', keys.pubB64, 'https://rules.example.invalid/pack.json', 5);
    assert.equal(added.ok, true, added.errorCode);
    assert.equal(added.publishers.length, 1);
    assert.equal(added.publishers[0].name, '示例');
    assert.equal(added.publishers[0].keyId, UpdMod.RulePackTrustStore.computeKeyId(nodeHasher, keys.pubB64));
    assert.equal(added.publishers[0].keyId.length, 16);
    assert.equal(store.addPublisher('again', 'ed25519', keys.pubB64, '', 6).errorCode, 'ERR_TRUST_DUPLICATE');
    assert.equal(store.addPublisher('P', 'ecdsa-p256-sha256', p256.pubB64, '', 7).ok, true);

    const reloaded = new UpdMod.RulePackTrustStore(storage, nodeHasher);
    assert.equal(reloaded.load().length, 2);

    storage.failWrites = true;
    const failed = reloaded.removePublisher(added.publishers[0].keyId);
    assert.equal(failed.ok, false);
    assert.equal(failed.errorCode, 'ERR_TRUST_PERSIST');
    assert.equal(reloaded.getPublishers().length, 2, 'memory matches disk after a failed write');
    storage.failWrites = false;
    assert.equal(reloaded.removePublisher('0000000000000000').errorCode, 'ERR_TRUST_NOT_FOUND');
    assert.equal(reloaded.removePublisher(added.publishers[0].keyId).publishers.length, 1);

    for (let i = 0; i < UpdMod.RULE_PACK_MAX_PUBLISHERS + 1; i++) {
      reloaded.addPublisher(`k${i}`, 'ed25519', makeKeys('ed25519').pubB64, '', 10 + i);
    }
    assert.equal(reloaded.getPublishers().length, UpdMod.RULE_PACK_MAX_PUBLISHERS);
    assert.equal(
      reloaded.addPublisher('extra', 'ed25519', makeKeys('ed25519').pubB64, '', 99).errorCode,
      'ERR_TRUST_TOO_MANY'
    );

    const broken = new MemoryStorage();
    broken.map.set(UpdMod.RULE_PACK_TRUST_STORAGE_KEY, '{oops');
    assert.deepEqual(new UpdMod.RulePackTrustStore(broken, nodeHasher).load(), []);

    const V = UpdMod.RulePackUpdate;
    assert.equal(V.validateUpdateUrl('https://rules.example.invalid/pack.json'), true);
    assert.equal(V.validateUpdateUrl('http://rules.example.invalid/pack.json'), false);
    assert.equal(V.validateUpdateUrl('https://user@rules.example.invalid/'), false);
    assert.equal(V.validateUpdateUrl('https://rules.example.invalid/a b'), false);
    assert.equal(V.validateUpdateUrl(`https://rules.example.invalid/${'a'.repeat(600)}`), false);
    assert.equal(V.maskUrlHost('https://rules.example.invalid/pack.json?token=1'), 'rules.example.invalid');
  });

  it('file bytes: BOM removed; empty, binary, invalid UTF-8 and oversized files refused', () => {
    const V = UpdMod.RulePackUpdate;
    const ok = V.decodePackBytes(new Uint8Array([0xef, 0xbb, 0xbf, 0x7b, 0x7d]));
    assert.equal(ok.ok, true);
    assert.equal(ok.text, '{}');
    assert.equal(V.decodePackBytes(new Uint8Array([])).errorCode, 'ERR_PACK_EMPTY');
    assert.equal(V.decodePackBytes(null).errorCode, 'ERR_PACK_READ');
    assert.equal(V.decodePackBytes(new Uint8Array([0x7b, 0x00, 0x7d])).errorCode, 'ERR_PACK_NOT_TEXT');
    assert.equal(V.decodePackBytes(new Uint8Array([0x7b, 0xc3, 0x28, 0x7d])).errorCode, 'ERR_PACK_NOT_TEXT');
    assert.equal(V.decodePackBytes(new Uint8Array(UpdMod.RULE_PACK_MAX_BYTES + 1).fill(0x20)).errorCode, 'ERR_PACK_TOO_LARGE');
  });

  it('every message exists in three languages without placeholders left', async () => {
    const V = UpdMod.RulePackUpdate;
    const codes = [
      'ERR_PACK_EMPTY', 'ERR_PACK_TOO_LARGE', 'ERR_PACK_NOT_TEXT', 'ERR_PACK_NOT_JSON', 'ERR_PACK_FORMAT',
      'ERR_PACK_FILE_TOO_LARGE', 'ERR_PACK_NO_TRUSTED_PUBLISHER', 'ERR_PACK_UNKNOWN_PUBLISHER', 'ERR_PACK_SIGNATURE',
      'ERR_PACK_VERIFY_UNAVAILABLE', 'ERR_PACK_INCOMPATIBLE', 'ERR_PACK_SAME_VERSION', 'ERR_PACK_NOT_NEWER',
      'ERR_PACK_INTEGRITY', 'ERR_PACK_CONTENT', 'ERR_PACK_TOO_MANY_RULES', 'ERR_PACK_REMOVES_SERVICE',
      'ERR_PACK_SESSION_ACTIVE', 'ERR_PACK_STALE_PREVIEW', 'ERR_PACK_NO_PREVIEW', 'ERR_PACK_APPLY_FAILED',
      'ERR_PACK_PICKER', 'ERR_PACK_READ', 'ERR_PACK_FETCH_URL', 'ERR_PACK_FETCH_REDIRECT', 'ERR_PACK_FETCH_HTTP',
      'ERR_PACK_FETCH_NETWORK', 'ERR_TRUST_NAME', 'ERR_TRUST_ALGORITHM', 'ERR_TRUST_KEY', 'ERR_TRUST_URL',
      'ERR_TRUST_DUPLICATE', 'ERR_TRUST_TOO_MANY', 'ERR_TRUST_PERSIST', 'ERR_TRUST_NOT_FOUND'
    ];
    const zh = LocaleMod.LocaleManager.getBundle('zh-Hans');
    const en = LocaleMod.LocaleManager.getBundle('en');
    for (const pref of ['zh-Hans', 'zh-Hant', 'en']) {
      const b = LocaleMod.LocaleManager.getBundle(pref);
      const seen = new Set();
      for (const code of codes) {
        const text = V.describeError(code, '2026.12.20-r1', ['服务甲'], 404, b);
        assert.ok(text.length > 0, `${pref} ${code}`);
        assert.ok(!text.includes('{'), `${pref} ${code}: ${text}`);
        seen.add(text);
      }
      assert.ok(seen.size >= codes.length - 2, 'messages say different things');
    }
    for (const k of [
      'rulePackUpdateIntro', 'rulePackPublishersTitle', 'rulePackNoPublisher', 'rulePackPublisherLine',
      'rulePackPublisherNoUrl', 'rulePackCheckUpdate', 'rulePackCheckUpdateA11y', 'rulePackRemovePublisher',
      'rulePackAddPublisher', 'rulePackAddName', 'rulePackAddKey', 'rulePackAddUrl', 'rulePackAddConfirm',
      'rulePackPublisherAdded', 'rulePackPublisherRemoved', 'rulePackImportFile', 'rulePackImportHint',
      'rulePackChecking', 'rulePackOffline', 'rulePackCancelled', 'rulePackPreviewTitle', 'rulePackPreviewVersion',
      'rulePackPreviewPublisher', 'rulePackPreviewDomains', 'rulePackPreviewCidrs', 'rulePackPreviewServices',
      'rulePackPreviewServicesAdded', 'rulePackPreviewServicesRemoved', 'rulePackPreviewKeeps', 'rulePackPreviewEffect',
      'rulePackApply', 'rulePackDiscard', 'rulePackApplied', 'rulePackNeedDisconnect'
    ]) {
      for (const pref of ['zh-Hans', 'zh-Hant', 'en']) {
        const b = LocaleMod.LocaleManager.getBundle(pref);
        assert.equal(typeof b[k], 'string', `${pref}.${k}`);
        assert.ok(b[k].length > 0, `${pref}.${k}`);
      }
      assert.notEqual(zh[k], en[k], k);
    }
    // The empty-trust message says plainly that no official key or update server is assumed.
    assert.match(zh.rulePackNoPublisher, /没有/);
  });

  it('a recovery gap cannot replace rule files via signed preview, local confirm, rollback or reset', async () => {
    const { ConnectionState: S } = ProbeModels;
    const { RulePackUpdate } = UpdMod;
    function loadMethods(file, names) {
      const src = readEts(file);
      const methods = names.map((name) => sliceBetween(src, name, '\n  }') + '\n  }').join('\n');
      return runInNewContext(stripTypeScriptTypes(`(class {\n${methods}\n})`, { mode: 'transform' }),
        { ConnectionState: S, RulePackUpdate });
    }
    const Controller = loadMethods('core/ConnectionController.ets', [
      'public hasPendingConfirmedRebuild(', 'public holdsSessionRuleFiles('
    ]);
    const Page = loadMethods('pages/Index.ets', [
      'private isConnectionStateBusyForProfileMutation(', 'private isRulePackHeldBySession(',
      'private handleConfirmRulePackUpdate(', 'private handleApplyRulePackMutation(',
      'private handleApplyRulePackPreview('
    ]);
    const { mgr, storage } = freshManager();
    const keys = makeKeys();
    const pubs = [publisherFor(keys)];
    const preview = await check(mgr, buildEnvelope({ keys }), pubs);
    assert.equal(preview.ok, true);
    const locale = LocaleMod.LocaleManager.getBundle('zh-Hans');
    for (const scenario of [
      { page: S.CONNECTING }, { page: S.CONNECTED }, { page: S.RETRYING }, { page: S.DISCONNECTING },
      { state: S.CONNECTED }, { state: S.RETRYING }, { recovery: true }, { pending: true },
      { stopping: true }, { rebuild: true }, { extension: true }, { state: S.FAILED, extension: true },
      { state: S.FAILED, free: true }, { state: S.ACTION_REQUIRED, free: true }, { free: true }
    ]) {
      const controller = Object.assign(new Controller(), {
        stateMachine: { getState: () => scenario.state ?? S.DISCONNECTED },
        activeStage2Mode: true, recoveryInProgress: !!scenario.recovery,
        pendingAutoRecovery: scenario.pending ? Promise.resolve() : null,
        controlledRebuildStopActive: !!scenario.stopping,
        rebuildGate: { hasPendingRebuild: () => !!scenario.rebuild },
        probeService: { getBridge: () => ({ loadExtensionSnapshot: () => ({ extensionAlive: !!scenario.extension }) }) }
      });
      const page = Object.assign(new Page(), {
        controller, connState: scenario.page ?? S.DISCONNECTED,
        rulePackManager: mgr, rulePackBusy: false, rulePackImporting: false,
        pendingRulePackPreview: null, rulePackPendingPreview: preview,
        rulePackTrustStore: { getPublishers: () => pubs },
        splitStore: { getEnabledServiceIds: () => [], getServiceNodeBindings: () => [], getServiceNodeOverrides: () => [] },
        getLocalizedBundle: () => locale, refreshSplitView() {},
        setRulePackMessage(text, error) { this.rulePackFeedbackText = text; this.rulePackFeedbackIsError = error; }
      });
      const label = JSON.stringify(scenario);
      assert.equal(page.isRulePackHeldBySession(), !scenario.free, label);
      if (scenario.free) continue;
      for (const op of [
        () => page.handleApplyRulePackPreview(),
        () => { page.pendingRulePackPreview = {}; page.handleConfirmRulePackUpdate(); },
        () => page.handleApplyRulePackMutation('rollback'),
        () => page.handleApplyRulePackMutation('baseline')
      ]) {
        page.rulePackFeedbackText = '';
        page.rulePackFeedbackIsError = false;
        op();
        assert.equal(page.rulePackFeedbackIsError, true, label);
        assert.equal(page.rulePackFeedbackText, locale.rulePackNeedDisconnect, label);
        assert.equal(page.rulePackPendingPreview, preview, 'a temporary hold preserves the checked preview');
        assert.deepEqual(storage.writes, [], label);
      }
    }
  });

  it('wiring: split page check/preview/apply/rollback, real loading chain, requests only on tap', () => {
    const index = readEts('pages/Index.ets');
    const appear = sliceBetween(index, 'aboutToAppear(): void {', '\n  private ');
    assert.ok(appear.includes('new RulePackTrustStore(fileBackend, shaHasher)'));
    assert.ok(!appear.includes('fetchRulePack'), 'no request at start-up');
    assert.equal(index.split('RulePackUpdateFetchService.fetchRulePack(').length - 1, 1);
    const checkUpd = sliceBetween(index, 'private async handleCheckRulePackUpdate(', '\n  private ');
    assert.ok(checkUpd.includes('RulePackUpdateFetchService.fetchRulePack('));
    assert.ok(checkUpd.includes('publisher.updateUrl'));
    assert.ok(checkUpd.includes('this.isPhysicalOnline'));
    const fileImp = sliceBetween(index, 'private async handleImportRulePackFile(', '\n  private ');
    assert.ok(fileImp.includes('RulePackFileService.pickAndReadRulePackFile('));
    const preview = sliceBetween(index, 'private async checkAndPreviewRulePack(', '\n  private ');
    for (const needle of [
      'RulePackUpdate.checkPackText(',
      'RulePackUpdate.collectProtectedServiceIds(',
      'manager.validateBundle(',
      'new HarmonyRulePackSignatureVerifier()',
      'myToken !== this.rulePackRequestToken'
    ]) {
      assert.ok(preview.includes(needle), needle);
    }
    const apply = sliceBetween(index, 'private handleApplyRulePackPreview(', '\n  private ');
    assert.ok(apply.includes('RulePackUpdate.applyPreview('));
    assert.ok(apply.includes('this.isRulePackHeldBySession()'));
    assert.ok(apply.includes('this.refreshSplitView();'), 'service groups reach the split store');
    const rollback = sliceBetween(index, 'onRollbackRulePack: () => {', 'onResetRulePackBaseline: () => {');
    assert.ok(rollback.includes("this.handleApplyRulePackMutation('rollback')"));
    const reset = sliceBetween(index, 'onResetRulePackBaseline: () => {', '},\n');
    assert.ok(reset.includes("this.handleApplyRulePackMutation('baseline')"));
    assert.ok(apply.includes('this.rulePackTrustStore.getPublishers()'));
    assert.ok(apply.includes('RulePackUpdate.collectProtectedServiceIds('));
    for (const [handler, op] of [
      ['handleApplyRulePackMutation', 'this.rulePackManager.rollbackToPrevious()'],
      ['handleApplyRulePackMutation', 'this.rulePackManager.resetToBundledBaseline()'],
      ['handleConfirmRulePackUpdate', 'RulePackUpdateCoordinator.applyConfirmedPreview(']
    ]) {
      const body = sliceBetween(index, `private ${handler}(`, '\n  private ');
      const gate = body.indexOf('RulePackUpdate.gateRuleReplacement(this.isRulePackHeldBySession())');
      const stop = body.indexOf('return;', gate);
      assert.ok(gate >= 0 && stop > gate && body.indexOf(op) > stop, op);
    }

    const fileSvc = readEts('services/RulePackFileService.ets');
    for (const needle of ['RULE_PACK_FILE_SUFFIXES.slice()', 'BackupBoundedStreamIo.readAllBytesBounded(', 'RULE_PACK_MAX_BYTES', 'fileIo.closeSync(', 'RulePackUpdate.decodePackBytes(']) {
      assert.ok(fileSvc.includes(needle), needle);
    }
    assert.ok(/finally \{[\s\S]*fileIo\.closeSync\(/.test(fileSvc));
    const fetchSvc = readEts('services/RulePackUpdateFetchService.ets');
    for (const needle of ['maxRedirects: 0', 'maxLimit: RULE_PACK_MAX_BYTES', 'RulePackUpdate.validateUpdateUrl(', 'client.destroy()']) {
      assert.ok(fetchSvc.includes(needle), needle);
    }
    const sigSvc = readEts('services/RulePackSignatureService.ets');
    for (const needle of ['cryptoFramework.createVerify(', "'Ed25519'", "'ECC256|SHA256'"]) {
      assert.ok(sigSvc.includes(needle), needle);
    }

    const view = readEts('ui/SplitTunnelTabView.ets');
    for (const needle of [
      'onImportRulePackFile: () => void = () => {};',
      'onCheckRulePackUpdate: (keyId: string) => void = () => {};',
      'onApplyRulePackPreview: () => void = () => {};',
      'onDiscardRulePackPreview: () => void = () => {};',
      'onAddRulePackPublisher: (name: string, algorithm: string, publicKeyBase64: string, updateUrl: string) => void = () => {};',
      'onRemoveRulePackPublisher: (keyId: string) => void = () => {};',
      '@Prop rulePackSessionActive: boolean = false;',
      'this.buildRulePackUpdateSection()'
    ]) {
      assert.ok(view.includes(needle), needle);
    }
    const section = sliceBetween(view, 'private buildRulePackUpdateSection()', '\n  @Builder');
    assert.ok((section.match(/\.accessibilityText\(/g) ?? []).length >= 4);
    assert.ok(section.includes('ThemeMetrics.TOUCH_MIN'));
    assert.ok(section.includes('.enabled(!this.rulePackSessionActive'), 'apply is disabled while connected');
  });
});
