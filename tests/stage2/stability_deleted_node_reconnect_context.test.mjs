// Stability review: no selected node / deleted node vs. the controller's cached reconnect context.
// The desktop card has no node name and its connect/reconnect go through the Home flow, which reads the
// saved selection. The controller's own automatic recovery (network back, L3 rebuild) instead reuses
// its cached `lastProfile` and per-app extra outbounds. A node deleted while no session runs (for
// example after a failure, which is not "busy" and so is not stopped first) could therefore come back
// on the next automatic recovery. Deleting it must drop that cached context; a running session is
// stopped before delete and is left alone here.
// Extracts the real controller methods; synthetic profile IDs only.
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
let ProbeModels;
let ControllerClass;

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

function extractMethods(relPath, methodNames, globals = {}) {
  const src = fs.readFileSync(path.join(ETS_ROOT, relPath), 'utf8');
  const stripped = stripTypeScriptTypes(src, { mode: 'transform' });
  const snippets = [];
  for (const name of methodNames) {
    const re = new RegExp(`(?:^|\\n)\\s*(?:public|private|protected)?\\s*(?:async\\s+)?${name}\\s*\\(`);
    const match = re.exec(stripped);
    if (!match) {
      throw new Error(`Method ${name} not found in ${relPath}`);
    }
    const braceStart = stripped.indexOf('{', match.index + match[0].length);
    let depth = 0;
    let inStr = null;
    let endIdx = -1;
    for (let i = braceStart; i < stripped.length; i++) {
      const ch = stripped[i];
      if (inStr) {
        if (ch === '\\') { i++; continue; }
        if (ch === inStr) inStr = null;
        continue;
      }
      if (ch === '/' && stripped[i + 1] === '/') {
        const nl = stripped.indexOf('\n', i);
        i = nl < 0 ? stripped.length : nl;
        continue;
      }
      if (ch === '"' || ch === "'" || ch === '`') { inStr = ch; continue; }
      if (ch === '{') depth++;
      else if (ch === '}') {
        depth--;
        if (depth === 0) { endIdx = i + 1; break; }
      }
    }
    if (endIdx < 0) throw new Error(`Unbalanced braces for ${name}`);
    snippets.push(stripped.slice(match.index, endIdx).replace(/^\s*(?:public|private|protected)\s+/, ''));
  }
  const fn = new Function(...Object.keys(globals), `return class Harness {\n${snippets.join('\n\n')}\n};`);
  return fn(...Object.values(globals));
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

function controllerWith(state) {
  const c = new ControllerClass();
  c.activeStage2Mode = true;
  c.reattachVerificationPending = false;
  c.stateMachine = { getState: () => state };
  c.lastClashGroupPlan = { leafOutbounds: [{ profileId: 'p_clash_leaf' }] };
  c.lastProfile = { profileId: 'p_deleted', label: 'synthetic' };
  c.lastDnsPolicy = { remoteDnsServer: '1.1.1.1' };
  c.lastTunConfig = { tunAddressCidr: '10.88.0.2/24' };
  c.lastExtraOutbounds = [{ profileId: 'p_app_node', outboundTag: 'out-x', dnsServerTag: 'dns-x', profile: { profileId: 'p_app_node' } }];
  c.lastServiceNodeBindings = ['svc=p_app_node'];
  return c;
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-stability-reconnect-ctx-'));
  transpileClosure('common/ProbeModels.ets', tmpDir, new Set());
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  ControllerClass = extractMethods(
    'core/ConnectionController.ets',
    ['hasActiveReconnectContext', 'clearRetainedSessionContextForDeletedProfiles', 'clearRetainedSessionContext', 'getActiveSessionExtraProfileIds',
      'sessionNode', 'sessionProfileId'],
    { ConnectionState: ProbeModels.ConnectionState }
  );
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Stability: a deleted node never comes back through automatic recovery', () => {
  it('drops the cached context when its primary or per-app node is deleted and no session runs', () => {
    const { ConnectionState } = ProbeModels;
    for (const state of [ConnectionState.FAILED, ConnectionState.DISCONNECTED, ConnectionState.ACTION_REQUIRED]) {
      const primary = controllerWith(state);
      assert.equal(primary.hasActiveReconnectContext(), true);
      assert.equal(primary.clearRetainedSessionContextForDeletedProfiles(['p_deleted'], false), true, state);
      assert.equal(primary.hasActiveReconnectContext(), false, 'every rebuild path refuses without lastProfile');
      assert.equal(primary.lastProfile, null);
      assert.deepEqual(primary.lastExtraOutbounds, []);
      assert.deepEqual(primary.lastServiceNodeBindings, []);
      assert.equal(primary.lastClashGroupPlan, null);
      assert.equal(primary.lastTunConfig, null);
      assert.equal(primary.lastDnsPolicy, null);
      const group = controllerWith(state);
      assert.equal(group.clearRetainedSessionContextForDeletedProfiles(['p_clash_leaf'], false), true);
      assert.equal(group.hasActiveReconnectContext(), false);

      const appNode = controllerWith(state);
      assert.equal(appNode.clearRetainedSessionContextForDeletedProfiles(['p_app_node'], false), true, 'a deleted per-app node too');
      assert.equal(appNode.hasActiveReconnectContext(), false);
    }
  });

  it('leaves a running session and unrelated deletions alone', () => {
    const { ConnectionState } = ProbeModels;
    for (const state of [ConnectionState.CONNECTED, ConnectionState.CONNECTING, ConnectionState.RETRYING, ConnectionState.DISCONNECTING]) {
      const c = controllerWith(state);
      assert.equal(c.clearRetainedSessionContextForDeletedProfiles(['p_deleted'], false), false, state);
      assert.equal(c.hasActiveReconnectContext(), true);
      assert.deepEqual(c.getActiveSessionExtraProfileIds(), ['p_app_node', 'p_clash_leaf']);
    }
    const unrelated = controllerWith(ConnectionState.FAILED);
    assert.equal(unrelated.clearRetainedSessionContextForDeletedProfiles(['p_other'], false), false);
    assert.equal(unrelated.clearRetainedSessionContextForDeletedProfiles([], false), false);
    assert.equal(unrelated.hasActiveReconnectContext(), true);
    const empty = controllerWith(ConnectionState.FAILED);
    empty.lastProfile = null;
    assert.equal(empty.clearRetainedSessionContextForDeletedProfiles(['p_deleted'], false), false);
  });

  it('wiring: every rebuild path needs lastProfile, and every delete path tells the controller', () => {
    const ctrl = readEts('core/ConnectionController.ets');
    assert.match(sliceBetween(ctrl, 'private executeAutoRecovery(', '\n  private '), /this\.executeAutoRecoveryOnce\(reason\)/);
    for (const name of ['private requestConfirmedRebuild(', 'private async launchConfirmedRebuildInternal(', 'private executeAutoRecoveryOnce(']) {
      const body = sliceBetween(ctrl, name, '\n  private ');
      assert.ok(body.includes('this.lastProfile === null'), name);
    }
    const index = readEts('pages/Index.ets');
    const delProfile = sliceBetween(index, 'private async handleDeleteProfile(', '\n  private ');
    assert.match(delProfile, /\.clearRetainedSessionContextForDeletedProfiles\(\s*\[profileId\],/);
    const delSub = sliceBetween(index, 'private async handleDeleteSubscription(', '\n  private ');
    assert.match(delSub, /\.clearRetainedSessionContextForDeletedProfiles\(\s*subProfileIds,/);
    const refresh = sliceBetween(index, 'private async handleConfirmSubscriptionRefresh(', '\n  private ');
    assert.match(refresh, /\.clearRetainedSessionContextForDeletedProfiles\(\s*removedIds,/);
  });
});
