// Manual node selection must survive save / subscription refresh / restart without silently
// moving the user's exit to an unrelated node:
// - A refresh that removes the selected node clears the selection (no fallback to profiles[0],
//   which is normally a node from another source), and a restart does not re-pick one either.
// - First import (single node or brand-new subscription) still auto-selects its first node.
// - A selected node that the refresh retains keeps its profileId and stays selected.
// Synthetic samples only: no real hosts, credentials, subscriptions or device data.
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
const SUB_URL = 'https://sub.example.com/feed';

let tmpDir = '';
let ProfileStoreMod;
let SecureVaultMod;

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
    if (!this.items.has(alias)) {
      return { ok: true, found: false, secretUtf8: '', errorCode: '', errorMessage: '' };
    }
    return { ok: true, found: true, secretUtf8: this.items.get(alias), errorCode: '', errorMessage: '' };
  }
  removeSecret(alias) {
    this.items.delete(alias);
    return { ok: true, errorCode: '', errorMessage: '' };
  }
}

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

function makeCandidate(label, host, uuid) {
  return {
    displayName: label,
    regionTag: 'SG',
    dedupHash: `${host}:443:${uuid.slice(0, 8)}`,
    profile: {
      profileId: '',
      label,
      protocol: 'vless',
      server: host,
      serverPort: 443,
      credential: uuid,
      tlsEnabled: true,
      serverName: 'edge.example.com',
      cipherMethod: 'none',
      alterId: 0
    }
  };
}

// Transpiles `entryRel` plus every relative runtime import it reaches (type-only imports are erased).
function transpileClosure(entryRel, outRoot) {
  const done = new Set();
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

function openStore(storage, backend) {
  return new ProfileStoreMod.ProfileStore(storage, new SecureVaultMod.SecureCredentialVault(backend));
}

function idByName(store, name) {
  const all = store.listProfiles('', 'recent');
  for (const meta of all) {
    if (meta.name === name) {
      return meta.profileId;
    }
  }
  return '';
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-profile-route-roundtrip-'));
  transpileClosure('core/ProfileStore.ets', tmpDir);
  SecureVaultMod = await import(pathToFileURL(path.join(tmpDir, 'core/SecureCredentialVault.mjs')).href);
  ProfileStoreMod = await import(pathToFileURL(path.join(tmpDir, 'core/ProfileStore.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('ProfileStore: manual node selection across subscription refresh and restart', () => {
  it('a refresh that removes the selected node clears the selection instead of switching to an unrelated node, and a restart does not re-pick one', () => {
    const storage = new MemoryStorage();
    const backend = new MemoryVaultBackend();
    const store = openStore(storage, backend);

    const manual = makeCandidate('Manual-JP', 'jp-manual.example.com', '11111111-1111-4111-8111-111111111111');
    const subHk = makeCandidate('Sub-HK', 'hk.example.com', '22222222-2222-4222-8222-222222222222');
    const subUs = makeCandidate('Sub-US', 'us.example.com', '33333333-3333-4333-8333-333333333333');

    assert.equal(store.commitCandidates([manual], 'single_uri').ok, true);
    assert.equal(store.commitSubscriptionImport('DemoSub', SUB_URL, true, [subHk, subUs]).ok, true);
    const subId = store.listSubscriptions()[0].sourceId;
    const manualId = idByName(store, 'Manual-JP');
    const hkId = idByName(store, 'Sub-HK');
    const usId = idByName(store, 'Sub-US');
    assert.ok(manualId.length > 0 && hkId.length > 0 && usId.length > 0);

    // The user manually picks the US node from the subscription as their exit.
    assert.equal(store.selectProfile(usId), true);
    assert.equal(store.getSelectedProfileId(), usId);

    // The subscription drops the US node on refresh.
    const diff = store.computeSubscriptionRefreshDiff(subId, [subHk]);
    assert.equal(diff.selectedProfileWillBeRemoved, true);
    const refresh = store.commitSubscriptionImport('DemoSub', SUB_URL, true, [subHk], subId);
    assert.equal(refresh.ok, true);

    assert.equal(store.getProfileMeta(usId), null, 'removed node must be gone');
    assert.notEqual(store.getSelectedProfileId(), manualId, 'must NOT silently switch the exit to the unrelated manual node');
    assert.notEqual(store.getSelectedProfileId(), hkId, 'must NOT silently switch the exit to another subscription node');
    assert.equal(store.getSelectedProfileId(), '', 'selection is cleared so the user chooses the next exit explicitly');
    assert.equal(refresh.selectedProfileId, '');
    const unresolved = store.resolveSelectedProfileForConnect();
    assert.equal(unresolved.ok, false);
    assert.equal(unresolved.errorCode, 'ERR_NO_PROFILE_SELECTED');

    // Restart: the cleared selection must not be replaced by the first stored node.
    const restarted = openStore(storage, backend);
    assert.equal(restarted.getProfileCount(), 2);
    assert.equal(restarted.getSelectedProfileId(), '', 'restart must not auto-pick an unrelated node');
    assert.equal(restarted.resolveSelectedProfileForConnect().errorCode, 'ERR_NO_PROFILE_SELECTED');

    // A later refresh of the same subscription still leaves the choice to the user.
    const subSg = makeCandidate('Sub-SG', 'sg.example.com', '44444444-4444-4444-8444-444444444444');
    assert.equal(restarted.commitSubscriptionImport('DemoSub', SUB_URL, true, [subHk, subSg], subId).ok, true);
    assert.equal(restarted.getSelectedProfileId(), '');

    // An explicit choice works and survives another restart.
    assert.equal(restarted.selectProfile(hkId), true);
    const afterChoice = openStore(storage, backend);
    assert.equal(afterChoice.getSelectedProfileId(), hkId);
    const resolved = afterChoice.resolveSelectedProfileForConnect();
    assert.ok(resolved.meta !== null && resolved.meta.profileId === hkId);
  });

  it('first import still auto-selects its first node (single node and brand-new subscription)', () => {
    const single = openStore(new MemoryStorage(), new MemoryVaultBackend());
    const manual = makeCandidate('Manual-JP', 'jp-manual.example.com', '11111111-1111-4111-8111-111111111111');
    const singleRes = single.commitCandidates([manual], 'single_uri');
    assert.equal(singleRes.ok, true);
    assert.equal(single.getSelectedProfileId(), idByName(single, 'Manual-JP'));
    assert.equal(singleRes.selectedProfileId, single.getSelectedProfileId());

    const storage = new MemoryStorage();
    const backend = new MemoryVaultBackend();
    const sub = openStore(storage, backend);
    const subHk = makeCandidate('Sub-HK', 'hk.example.com', '22222222-2222-4222-8222-222222222222');
    const subUs = makeCandidate('Sub-US', 'us.example.com', '33333333-3333-4333-8333-333333333333');
    const subRes = sub.commitSubscriptionImport('DemoSub', SUB_URL, true, [subHk, subUs]);
    assert.equal(subRes.ok, true);
    assert.equal(sub.getSelectedProfileId(), idByName(sub, 'Sub-HK'));
    assert.equal(subRes.selectedProfileId, sub.getSelectedProfileId());
    assert.equal(openStore(storage, backend).getSelectedProfileId(), idByName(sub, 'Sub-HK'));
  });

  it('a selected node retained by the refresh keeps its id and stays selected across reordering and restart', () => {
    const storage = new MemoryStorage();
    const backend = new MemoryVaultBackend();
    const store = openStore(storage, backend);
    const manual = makeCandidate('Manual-JP', 'jp-manual.example.com', '11111111-1111-4111-8111-111111111111');
    const subHk = makeCandidate('Sub-HK', 'hk.example.com', '22222222-2222-4222-8222-222222222222');
    const subUs = makeCandidate('Sub-US', 'us.example.com', '33333333-3333-4333-8333-333333333333');
    const subSg = makeCandidate('Sub-SG', 'sg.example.com', '44444444-4444-4444-8444-444444444444');

    assert.equal(store.commitCandidates([manual], 'single_uri').ok, true);
    assert.equal(store.commitSubscriptionImport('DemoSub', SUB_URL, true, [subHk, subUs]).ok, true);
    const subId = store.listSubscriptions()[0].sourceId;
    const usId = idByName(store, 'Sub-US');
    assert.equal(store.selectProfile(usId), true);

    // Same node, new order, one node added and one removed around it.
    const refresh = store.commitSubscriptionImport('DemoSub', SUB_URL, true, [subSg, subUs], subId);
    assert.equal(refresh.ok, true);
    assert.equal(idByName(store, 'Sub-US'), usId, 'retained node keeps its profileId so bindings and selection follow it');
    assert.equal(store.getSelectedProfileId(), usId);
    assert.equal(openStore(storage, backend).getSelectedProfileId(), usId);
  });
});
