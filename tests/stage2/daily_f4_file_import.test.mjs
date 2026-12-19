// Daily feature 4: "import from file" on the profiles page.
// - The user picks ONE .txt / .yaml / .yml / .json file with the system picker (no storage permission).
// - The text goes through the SAME auto-detection, size / count limits, de-duplication, masked preview
//   and explicit confirm-to-save as pasted text.
// - A web address found in the file is never requested automatically.
// - Cancel, oversize, empty and damaged files change nothing that is saved.
// Synthetic content only: example.com hosts and made-up ids.
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

let tmpDir = '';
let FileImportMod;
let ProfileStoreMod;
let SecureVaultMod;
let LocaleMod;

class MemoryStorage {
  constructor() {
    this.map = new Map();
  }
  readText(key) {
    return this.map.has(key) ? this.map.get(key) : null;
  }
  writeTextAtomic(key, value) {
    this.map.set(key, value);
    return true;
  }
  deleteKey(key) {
    this.map.delete(key);
    return true;
  }
}

class MemoryVaultBackend {
  constructor() {
    this.items = new Map();
  }
  isAvailable() {
    return true;
  }
  putSecret(alias, secretUtf8) {
    this.items.set(alias, secretUtf8);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
  getSecret(alias) {
    return this.items.has(alias)
      ? { ok: true, found: true, secretUtf8: this.items.get(alias), errorCode: '', errorMessage: '' }
      : { ok: true, found: false, secretUtf8: '', errorCode: '', errorMessage: '' };
  }
  removeSecret(alias) {
    this.items.delete(alias);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
}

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

function utf8(text) {
  return new Uint8Array(Buffer.from(text, 'utf8'));
}

function vlessUri(index) {
  const hex = index.toString(16).padStart(12, '0');
  return `vless://11111111-1111-4111-8111-${hex}@node${index}.example.com:443?encryption=none&security=tls&sni=edge.example.com&type=tcp#Node-${index}`;
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-daily-f4-'));
  const done = new Set();
  transpileClosure('core/ProfileFileImport.ets', tmpDir, done);
  transpileClosure('core/ProfileStore.ets', tmpDir, done);
  transpileClosure('core/LocaleManager.ets', tmpDir, done);
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  FileImportMod = await load('core/ProfileFileImport.mjs');
  ProfileStoreMod = await load('core/ProfileStore.mjs');
  SecureVaultMod = await load('core/SecureCredentialVault.mjs');
  LocaleMod = await load('core/LocaleManager.mjs');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Daily feature 4: import profiles from a file', () => {
  it('accepts only .txt / .yaml / .yml / .json file names', () => {
    const F = FileImportMod.ProfileFileImport;
    assert.deepEqual(FileImportMod.PROFILE_IMPORT_FILE_SUFFIXES, ['.txt', '.yaml', '.yml', '.json']);
    for (const ok of ['nodes.txt', 'Clash.YAML', 'a.yml', 'box.Json', 'my.nodes.txt']) {
      assert.equal(F.isAllowedFileName(ok), true, ok);
    }
    for (const bad of ['nodes.conf', 'archive.zip', 'noextension', '', '.txt.exe', 'nodes.txt.bak']) {
      assert.equal(F.isAllowedFileName(bad), false, bad);
    }
  });

  it('rejects oversize, empty, wrong-type and non-text files without producing any text', () => {
    const F = FileImportMod.ProfileFileImport;
    const max = FileImportMod.PROFILE_IMPORT_FILE_MAX_BYTES;

    const declaredTooLarge = F.decodeFileBytes('big.txt', max + 1, utf8('x'));
    assert.equal(declaredTooLarge.ok, false);
    assert.equal(declaredTooLarge.errorCode, 'ERR_FILE_IMPORT_TOO_LARGE');
    assert.equal(declaredTooLarge.text, '');

    const actualTooLarge = F.decodeFileBytes('big.txt', -1, new Uint8Array(max + 1).fill(0x61));
    assert.equal(actualTooLarge.errorCode, 'ERR_FILE_IMPORT_TOO_LARGE');

    assert.equal(F.decodeFileBytes('empty.txt', 0, new Uint8Array(0)).errorCode, 'ERR_FILE_IMPORT_EMPTY');
    assert.equal(F.decodeFileBytes('blank.txt', 5, utf8(' \n\t\n ')).errorCode, 'ERR_FILE_IMPORT_EMPTY');
    assert.equal(
      F.decodeFileBytes('bom.txt', 3, new Uint8Array([0xef, 0xbb, 0xbf])).errorCode,
      'ERR_FILE_IMPORT_EMPTY'
    );

    assert.equal(F.decodeFileBytes('nodes.conf', 4, utf8('abcd')).errorCode, 'ERR_FILE_IMPORT_TYPE');
    assert.equal(
      F.decodeFileBytes('binary.txt', 4, new Uint8Array([0x61, 0x00, 0x62, 0x63])).errorCode,
      'ERR_FILE_IMPORT_NOT_TEXT'
    );
    assert.equal(
      F.decodeFileBytes('badutf8.txt', 3, new Uint8Array([0xc3, 0x28, 0x61])).errorCode,
      'ERR_FILE_IMPORT_NOT_TEXT'
    );
    assert.equal(F.decodeFileBytes('unreadable.txt', 10, null).errorCode, 'ERR_FILE_IMPORT_READ');

    for (const res of [declaredTooLarge, actualTooLarge]) {
      assert.equal(res.cancelled, false);
    }
  });

  it('decodes a valid text file and strips the UTF-8 byte order mark', () => {
    const body = `${vlessUri(1)}\n${vlessUri(2)}\n`;
    const withBom = new Uint8Array([0xef, 0xbb, 0xbf, ...utf8(body)]);
    const res = FileImportMod.ProfileFileImport.decodeFileBytes('nodes.txt', withBom.byteLength, withBom);
    assert.equal(res.ok, true);
    assert.equal(res.errorCode, '');
    assert.equal(res.text, body);
    assert.equal(res.displayFileName, 'nodes.txt');
    assert.equal(res.byteLength, withBom.byteLength);
  });

  it('runs the file text through the same detection, de-duplication and count limit as pasted text', () => {
    const F = FileImportMod.ProfileFileImport;
    const plan = F.planFromText(`${vlessUri(1)}\n${vlessUri(2)}\n${vlessUri(2)}\n`, new Set());
    assert.equal(plan.action, 'preview');
    assert.ok(plan.preview !== null && plan.preview.valid, JSON.stringify(plan.preview && plan.preview.errors));
    assert.equal(plan.preview.candidates.length, 2);
    assert.equal(plan.stagedHttpsUrl, '');

    const existing = new Set([plan.preview.candidates[0].dedupHash]);
    const again = F.planFromText(`${vlessUri(1)}\n${vlessUri(3)}\n`, existing);
    assert.equal(again.preview.candidates.length, 1, 'a node that is already saved is not offered again');
    assert.ok(again.preview.duplicateCount >= 1);

    const many = [];
    for (let i = 1; i <= 300; i++) {
      many.push(vlessUri(i));
    }
    const capped = F.planFromText(many.join('\n'), new Set());
    assert.equal(capped.action, 'preview');
    assert.ok(capped.preview.candidates.length <= 256, 'the per-import node limit still applies');
    assert.ok(capped.preview.truncatedCount > 0 || capped.preview.warnings.length > 0);
  });

  it('never requests a web address found in the file: it is only staged for an explicit tap', () => {
    const F = FileImportMod.ProfileFileImport;
    const plan = F.planFromText('https://sub.example.com/feed?token=synthetic\n', new Set());
    assert.equal(plan.action, 'needs_explicit_fetch');
    assert.equal(plan.preview, null);
    assert.ok(plan.stagedHttpsUrl.startsWith('https://sub.example.com/'));
    assert.ok(plan.maskedHost.length > 0);

    const moduleSrc = readEts('core/ProfileFileImport.ets');
    assert.ok(!/@kit\.NetworkKit|http\.createHttp|rcp\.|fetch\(/.test(moduleSrc), 'the import policy has no way to reach the network');

    const view = readEts('ui/ProfilesTabView.ets');
    const start = view.indexOf('private triggerFileImportFromPanel(');
    assert.ok(start >= 0, 'the profiles page has a file import handler');
    const end = view.indexOf('\n  private ', start + 10);
    const handler = view.slice(start, end);
    assert.ok(handler.includes('ProfileFileImport.planFromText('));
    assert.ok(!handler.includes('triggerHttpsSubscriptionPreview('), 'the file handler never starts a fetch');
    assert.ok(!handler.includes('onFetchAndPreviewSubscription('), 'the file handler never starts a fetch');
  });

  it('a damaged or unrecognised file yields an invalid preview and nothing to save', () => {
    const F = FileImportMod.ProfileFileImport;
    for (const body of ['{ "outbounds": [ { "type": "vless", ', 'proxies:\n  - name: broken\n    type: [unclosed', 'just some notes']) {
      const plan = F.planFromText(body, new Set());
      assert.equal(plan.action, 'preview');
      assert.equal(plan.preview.valid, false, body);
      assert.equal(plan.preview.candidates.length, 0);
    }
  });

  it('cancel, oversize, empty and damaged files leave the saved profiles untouched', () => {
    const storage = new MemoryStorage();
    const store = new ProfileStoreMod.ProfileStore(
      storage,
      new SecureVaultMod.SecureCredentialVault(new MemoryVaultBackend())
    );
    const F = FileImportMod.ProfileFileImport;
    const first = F.planFromText(`${vlessUri(1)}\n`, new Set());
    assert.equal(store.commitCandidates(first.preview.candidates, first.preview.sourceKind).ok, true);
    const savedBefore = storage.readText(ProfileStoreMod.PROFILES_STORAGE_KEY);
    const selectedBefore = store.getSelectedProfileId();

    const cancelled = F.cancelledResult();
    assert.equal(cancelled.ok, false);
    assert.equal(cancelled.cancelled, true);
    assert.equal(cancelled.errorCode, 'ERR_FILE_IMPORT_CANCELLED');
    F.decodeFileBytes('big.txt', FileImportMod.PROFILE_IMPORT_FILE_MAX_BYTES + 1, utf8('x'));
    F.decodeFileBytes('empty.txt', 0, new Uint8Array(0));
    F.planFromText('{ broken json', new Set());

    assert.equal(storage.readText(ProfileStoreMod.PROFILES_STORAGE_KEY), savedBefore);
    assert.equal(store.getProfileCount(), 1);
    assert.equal(store.getSelectedProfileId(), selectedBefore);
  });

  it('explains every failure in plain words in all three locales', () => {
    const F = FileImportMod.ProfileFileImport;
    const codes = [
      'ERR_FILE_IMPORT_TYPE', 'ERR_FILE_IMPORT_TOO_LARGE', 'ERR_FILE_IMPORT_EMPTY',
      'ERR_FILE_IMPORT_NOT_TEXT', 'ERR_FILE_IMPORT_READ', 'ERR_FILE_IMPORT_PICKER'
    ];
    for (const pref of ['zh-Hans', 'zh-Hant', 'en']) {
      const bundle = LocaleMod.LocaleManager.getBundle(pref);
      for (const key of [
        'profilesImportFromFileBtn', 'profilesImportFileHint', 'profilesImportFileReading',
        'profilesImportFileLoaded', 'profilesImportFileNeedsFetch'
      ]) {
        assert.ok(typeof bundle[key] === 'string' && bundle[key].length > 0, `${pref}.${key}`);
      }
      const seen = new Set();
      for (const code of codes) {
        const msg = F.describeError(code, bundle);
        assert.ok(msg.length > 0, `${pref} ${code}`);
        seen.add(msg);
      }
      assert.equal(seen.size, codes.length, `${pref}: each failure has its own explanation`);
      assert.equal(F.describeError('ERR_FILE_IMPORT_CANCELLED', bundle), '', 'cancelling is not an error to report');
    }
  });

  it('the picker service asks for the four suffixes only and no storage permission', () => {
    const svc = readEts('services/ProfileImportFileService.ets');
    assert.ok(svc.includes('new picker.DocumentViewPicker(context)'));
    assert.ok(svc.includes('selectOptions.maxSelectNumber = 1'));
    assert.ok(svc.includes('selectOptions.fileSuffixFilters = PROFILE_IMPORT_FILE_SUFFIXES.slice()'));
    assert.ok(svc.includes('PROFILE_IMPORT_FILE_MAX_BYTES'), 'the read is bounded');
    assert.ok(!/abilityAccessCtrl|requestPermissionsFromUser|ohos\.permission\./.test(svc), 'no permission is requested');
    assert.ok(!/@kit\.NetworkKit|http\./.test(svc), 'the service never touches the network');

    const moduleJson = fs.readFileSync(path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'module.json5'), 'utf8');
    assert.ok(!/READ_MEDIA|WRITE_MEDIA|FILE_ACCESS_MANAGER|READ_WRITE_DOWNLOAD/.test(moduleJson), 'no storage permission was added');

    const view = readEts('ui/ProfilesTabView.ets');
    assert.ok(view.includes('this.t().profilesImportFromFileBtn'));
    assert.ok(view.includes('onRequestImportFile: ('));
    const index = readEts('pages/Index.ets');
    assert.ok(index.includes('ProfileImportFileService.pickAndReadProfileFile('));
    assert.ok(index.includes('onRequestImportFile: ('));
  });
});
