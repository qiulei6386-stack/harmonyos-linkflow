// Daily feature 3: star apps in the split page's app list and show "favorites only".
// - Reuses SplitTunnelStore.favoriteIds; starring / un-starring changes ONLY the favorites.
// - A failed save rolls the favorite back; a saved favorite survives a restart.
// - App favorites (SplitTunnelStore) and node favorites (ProfileStore) never mix.
// Synthetic storage only.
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
const SELF_BUNDLE = 'com.linkflow.client.demo';

let tmpDir = '';
let SplitMod;
let ProfileStoreMod;
let SecureVaultMod;
let LocaleMod;

class MemoryStorage {
  constructor() {
    this.map = new Map();
    this.failWrites = false;
  }
  readText(key) {
    return this.map.has(key) ? this.map.get(key) : null;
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

function catalogId(name) {
  const cand = SplitMod.SplitTunnelStore.getSharedSearchEngine().getCandidateByName(name);
  assert.ok(cand !== null, `catalog candidate ${name} must exist`);
  return cand.stableId;
}

function scopeSignature(store) {
  const res = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
  return JSON.stringify({
    snapshot: store.captureEditableSnapshot(),
    fingerprint: res.candidateScopeFingerprint,
    requiresConfirmation: res.requiresScopeConfirmation,
    trusted: res.trustedApplications,
    blocked: res.blockedApplications
  });
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-daily-f3-'));
  const done = new Set();
  transpileClosure('core/SplitTunnelStore.ets', tmpDir, done);
  transpileClosure('core/ProfileStore.ets', tmpDir, done);
  transpileClosure('core/LocaleManager.ets', tmpDir, done);
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  SplitMod = await load('core/SplitTunnelStore.mjs');
  ProfileStoreMod = await load('core/ProfileStore.mjs');
  SecureVaultMod = await load('core/SecureCredentialVault.mjs');
  LocaleMod = await load('core/LocaleManager.mjs');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Daily feature 3: app favorites in the split app list', () => {
  it('starring an app changes only the favorites and lists it under favorites', () => {
    const storage = new MemoryStorage();
    const store = new SplitMod.SplitTunnelStore(storage);
    const linkedIn = catalogId('LinkedIn');
    const before = scopeSignature(store);
    assert.equal(store.isFavoriteApp(linkedIn), false);

    const res = store.toggleFavoriteDetailed(linkedIn);
    assert.equal(res.ok, true);
    assert.equal(res.isFavorite, true);
    assert.equal(store.isFavoriteApp(linkedIn), true);
    assert.ok(store.getFavoriteAppIds().includes(linkedIn));
    assert.ok(
      store.getFavoriteCatalogApps().some((item) => item.candidate.stableId === linkedIn),
      'the starred catalog app is listed under favorites'
    );
    assert.equal(scopeSignature(store), before, 'starring must not change scope, exceptions, nodes or confirmation');
  });

  it('a saved favorite survives a restart and can be removed again', () => {
    const storage = new MemoryStorage();
    const store = new SplitMod.SplitTunnelStore(storage);
    const linkedIn = catalogId('LinkedIn');
    const telegram = catalogId('Telegram');
    assert.equal(store.toggleFavoriteDetailed(linkedIn).ok, true);
    assert.equal(store.toggleFavoriteDetailed(telegram).ok, true);

    const restarted = new SplitMod.SplitTunnelStore(storage);
    assert.equal(restarted.isFavoriteApp(linkedIn), true);
    assert.equal(restarted.isFavoriteApp(telegram), true);

    const removed = restarted.toggleFavoriteDetailed(linkedIn);
    assert.equal(removed.ok, true);
    assert.equal(removed.isFavorite, false);
    const again = new SplitMod.SplitTunnelStore(storage);
    assert.equal(again.isFavoriteApp(linkedIn), false);
    assert.equal(again.isFavoriteApp(telegram), true);
    assert.deepEqual(
      again.getFavoriteCatalogApps().map((item) => item.candidate.stableId),
      [telegram]
    );
  });

  it('a failed save rolls the favorite back and says so', () => {
    const storage = new MemoryStorage();
    const store = new SplitMod.SplitTunnelStore(storage);
    const linkedIn = catalogId('LinkedIn');
    const idsBefore = store.getFavoriteAppIds();

    storage.failWrites = true;
    const failed = store.toggleFavoriteDetailed(linkedIn);
    assert.equal(failed.ok, false);
    assert.equal(failed.isFavorite, false, 'the reported state is the real, unchanged one');
    assert.ok(failed.errorMessage.length > 0);
    assert.equal(store.isFavoriteApp(linkedIn), false);
    assert.deepEqual(store.getFavoriteAppIds(), idsBefore);
    assert.equal(store.toggleFavorite(linkedIn), false, 'the legacy API also reports the unchanged state');
    assert.equal(store.isFavoriteApp(linkedIn), false);

    storage.failWrites = false;
    assert.equal(new SplitMod.SplitTunnelStore(storage).isFavoriteApp(linkedIn), false);

    // Removing a favorite that cannot be saved keeps it.
    assert.equal(store.toggleFavoriteDetailed(linkedIn).ok, true);
    storage.failWrites = true;
    const failedRemove = store.toggleFavoriteDetailed(linkedIn);
    assert.equal(failedRemove.ok, false);
    assert.equal(failedRemove.isFavorite, true);
    assert.equal(store.isFavoriteApp(linkedIn), true);
  });

  it('rejects an empty id and cleans a damaged stored list on load', () => {
    const storage = new MemoryStorage();
    const store = new SplitMod.SplitTunnelStore(storage);
    assert.equal(store.toggleFavoriteDetailed('   ').ok, false);

    const linkedIn = catalogId('LinkedIn');
    assert.equal(store.toggleFavoriteDetailed(linkedIn).ok, true);
    const key = SplitMod.SPLIT_TUNNEL_STORAGE_KEY;
    const doc = JSON.parse(storage.readText(key));
    doc.favoriteIds = [linkedIn, 7, '', '  ', linkedIn, null, ` ${linkedIn} `];
    storage.map.set(key, JSON.stringify(doc));
    const reloaded = new SplitMod.SplitTunnelStore(storage);
    assert.deepEqual(reloaded.getFavoriteAppIds(), [linkedIn]);
  });

  it('app favorites and node favorites live in different stores and never affect each other', () => {
    const splitStorage = new MemoryStorage();
    const split = new SplitMod.SplitTunnelStore(splitStorage);
    const profileStorage = new MemoryStorage();
    const profiles = new ProfileStoreMod.ProfileStore(
      profileStorage,
      new SecureVaultMod.SecureCredentialVault(new MemoryVaultBackend())
    );
    const cand = {
      displayName: 'Synthetic Node',
      regionTag: 'SG',
      dedupHash: 'synthetic-node-hash',
      profile: {
        profileId: '',
        label: 'Synthetic Node',
        protocol: 'vless',
        server: 'node.example.com',
        serverPort: 443,
        credential: '11111111-1111-4111-8111-111111111111',
        tlsEnabled: true,
        serverName: 'edge.example.com',
        cipherMethod: 'none',
        alterId: 0
      }
    };
    assert.equal(profiles.commitCandidates([cand], 'single_uri').ok, true);
    const nodeId = profiles.getSelectedProfileId();
    const appFavsBefore = split.getFavoriteAppIds();

    assert.equal(profiles.toggleFavorite(nodeId), true);
    assert.deepEqual(split.getFavoriteAppIds(), appFavsBefore, 'a node favorite never becomes an app favorite');
    assert.equal(split.isFavoriteApp(nodeId), false);

    const linkedIn = catalogId('LinkedIn');
    assert.equal(split.toggleFavoriteDetailed(linkedIn).ok, true);
    const nodeMeta = profiles.getProfileMeta(nodeId);
    assert.equal(nodeMeta.isFavorite, true);
    assert.equal(profiles.getProfileMeta(linkedIn), null, 'an app favorite never becomes a node');
    assert.equal(profileStorage.readText(ProfileStoreMod.PROFILES_STORAGE_KEY).includes(linkedIn), false);
  });

  it('the split page shows a star on every app card and a favorites-only view, wired to the store with rollback feedback', () => {
    const view = readEts('ui/SplitTunnelTabView.ets');
    assert.match(view, /@Prop favoriteAppIds: Array<string> = \[\];/);
    assert.match(view, /@Prop favoriteApps: Array<AppSearchResultItem> = \[\];/);
    assert.ok(view.includes('onToggleFavoriteApp: (stableId: string) => void'));
    assert.match(view, /@State private appFavoritesOnly: boolean = false;/);
    assert.ok(view.includes('this.onToggleFavoriteApp(item.candidate.stableId)'), 'the app card carries the star');
    assert.ok(view.includes('if (this.appFavoritesOnly) {'), 'favorites-only replaces the regular lists');
    assert.ok(view.includes('this.t().splitFavOnlyToggle'));
    assert.ok(view.includes('this.t().splitFavEmpty'));

    const index = readEts('pages/Index.ets');
    assert.ok(index.includes('this.splitStore.toggleFavoriteDetailed(stableId)'), 'Index uses the rollback-aware store call');
    assert.ok(index.includes('favoriteAppIds: this.splitFavoriteAppIds'));
    assert.ok(index.includes('favoriteApps: this.splitFavoriteApps'));
    assert.ok(index.includes('splitFavSaveFailed'), 'a failed save is reported to the user');
  });

  it('all three locales carry the favorites copy', () => {
    const keys = [
      'splitFavOnlyToggle', 'splitFavCount', 'splitFavAdd', 'splitFavRemove', 'splitFavAddA11y',
      'splitFavRemoveA11y', 'splitFavEmpty', 'splitFavEmptyForQuery', 'splitFavListHint', 'splitFavSaveFailed'
    ];
    for (const pref of ['zh-Hans', 'zh-Hant', 'en']) {
      const bundle = LocaleMod.LocaleManager.getBundle(pref);
      for (const key of keys) {
        assert.ok(typeof bundle[key] === 'string' && bundle[key].length > 0, `${pref}.${key}`);
      }
      assert.ok(bundle.splitFavCount.includes('{n}'), `${pref}.splitFavCount`);
      assert.ok(bundle.splitFavAddA11y.includes('{app}'), `${pref}.splitFavAddA11y`);
    }
  });
});
