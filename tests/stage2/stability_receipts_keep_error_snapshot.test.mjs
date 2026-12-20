// Stability review: `persistReceiptsSnapshotWhenNotRunning` in the VPN extension.
// When the core is not running and a critical UI command is acknowledged, the extension writes its
// receipts. It used to build a fresh "CONNECTING" snapshot for that, which overwrote a failure of the
// same generation (state, phase, error code and message), so the UI could no longer read why it failed.
// A failure of the current generation must stay readable; only the receipts are added to it.
// Extracts the real methods from the extension source; synthetic snapshot values only.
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
let VPN_EVENT_CODE_RECOVERY;
let VPN_EVENT_CODE_ERROR;

let tmpDir = '';
let ProbeModels;
let ExtensionClass;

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

// Same extraction approach as the archived receipt-queue suite: real method bodies in a harness class.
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
    const startIdx = match.index;
    const braceStart = stripped.indexOf('{', match.index + match[0].length);
    let depth = 0;
    let inStr = null;
    let inLineComment = false;
    let inBlockComment = false;
    let endIdx = -1;
    for (let i = braceStart; i < stripped.length; i++) {
      const ch = stripped[i];
      const next = stripped[i + 1];
      if (inLineComment) {
        if (ch === '\n') inLineComment = false;
        continue;
      }
      if (inBlockComment) {
        if (ch === '*' && next === '/') { inBlockComment = false; i++; }
        continue;
      }
      if (inStr) {
        if (ch === '\\') { i++; continue; }
        if (ch === inStr) inStr = null;
        continue;
      }
      if (ch === '/' && next === '/') { inLineComment = true; i++; continue; }
      if (ch === '/' && next === '*') { inBlockComment = true; i++; continue; }
      if (ch === '"' || ch === "'" || ch === '`') { inStr = ch; continue; }
      if (ch === '{') depth++;
      else if (ch === '}') {
        depth--;
        if (depth === 0) { endIdx = i + 1; break; }
      }
    }
    if (endIdx < 0) throw new Error(`Unbalanced braces for ${name}`);
    const body = stripped.slice(startIdx, endIdx).replace(/^\s*(?:public|private|protected)\s+/, '');
    snippets.push(body);
  }
  const argNames = Object.keys(globals);
  const argVals = Object.values(globals);
  const fn = new Function(...argNames, `return class Harness {\n${snippets.join('\n\n')}\n};`);
  return fn(...argVals);
}

function snapshot(gen, lifecycle, phase, mirror, extra = {}) {
  return {
    generation: gen,
    requestId: `req_${gen}`,
    lifecycleState: lifecycle,
    phase,
    connectionStateMirror: mirror,
    dataPlaneAttached: false,
    coreRunning: false,
    tunFd: -1,
    previousTunFd: -1,
    lastCommandReceipts: [],
    extensionAlive: true,
    destroyResult: ProbeModels.VpnDestroyResult.NONE,
    lastErrorCode: 0,
    lastErrorMessage: '',
    updatedAtMs: 1,
    note: '',
    ...extra
  };
}

function makeExtension(gen, existing) {
  const ext = new ExtensionClass();
  ext.activeGeneration = gen;
  ext.activeRequestId = `req_${gen}`;
  ext.destroying = false;
  ext.coreRunning = false;
  ext.currentTunFd = -1;
  ext.currentTunMtu = 1400;
  ext.netCoalescer = { getStats: () => ({ networkEpoch: 3 }) };
  ext.recoveryExecutor = null;
  ext.buildRecoverySummary = () => undefined;
  ext.currentRebuildMarker = () => undefined;
  ext.recentCommandReceipts = [
    { uiInstanceId: 'ui_synthetic', seq: 7, action: 'SET_LOW_POWER', accepted: true, generation: gen, handledAtMs: 2 }
  ];
  ext.lastHandledCmdSeq = 7;
  ext.lastHandledCmdAction = 'SET_LOW_POWER';
  const saved = [];
  const events = [];
  ext.bridge = { loadExtensionSnapshot: () => JSON.parse(JSON.stringify(existing)) };
  ext.saveExtensionSnapshot = (snap) => {
    saved.push(JSON.parse(JSON.stringify(snap)));
  };
  ext.publishStateEvent = (code, note) => {
    events.push([code, note]);
  };
  return { ext, saved, events };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-stability-receipts-'));
  const done = new Set();
  transpileClosure('common/ProbeModels.ets', tmpDir, done);
  transpileClosure('common/VpnEventProtocol.ets', tmpDir, done);
  ({ VPN_EVENT_CODE_RECOVERY, VPN_EVENT_CODE_ERROR } = await import(pathToFileURL(path.join(tmpDir, 'common/VpnEventProtocol.mjs')).href));
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  ExtensionClass = extractMethods(
    'vpn/LinkFlowVpnExtensionAbility.ets',
    ['buildBaseSnapshot', 'persistReceiptsSnapshotWhenNotRunning'],
    {
      ConnectionState: ProbeModels.ConnectionState,
      ExtensionLifecycleState: ProbeModels.ExtensionLifecycleState,
      Stage1ProbePhase: ProbeModels.Stage1ProbePhase,
      VpnDestroyResult: ProbeModels.VpnDestroyResult,
      VPN_EVENT_CODE_RECOVERY,
      VPN_EVENT_CODE_ERROR
    }
  );
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Stability: receipts written while the core is not running', () => {
  it('keeps a failure of the same generation readable and only adds the receipts', () => {
    const { ConnectionState, ExtensionLifecycleState, Stage1ProbePhase } = ProbeModels;
    const cases = [
      snapshot(5, ExtensionLifecycleState.ERROR, Stage1ProbePhase.ERROR, ConnectionState.FAILED, {
        lastErrorCode: 2203004,
        lastErrorMessage: 'synthetic create failure',
        coreErrorCode: 'ERR_CORE_START',
        note: 'core start failed'
      }),
      snapshot(5, ExtensionLifecycleState.ERROR, Stage1ProbePhase.AUTH_DENIED, ConnectionState.ACTION_REQUIRED, {
        lastErrorCode: 2203001,
        lastErrorMessage: 'synthetic auth denied',
        note: 'auth denied'
      })
    ];
    for (const existing of cases) {
      const { ext, saved, events } = makeExtension(5, existing);
      ext.persistReceiptsSnapshotWhenNotRunning('critical_queue_receipts_updated');
      assert.equal(saved.length, 1);
      const out = saved[0];
      assert.equal(out.lifecycleState, existing.lifecycleState);
      assert.equal(out.phase, existing.phase);
      assert.equal(out.connectionStateMirror, existing.connectionStateMirror, 'not turned into CONNECTING');
      assert.equal(out.lastErrorCode, existing.lastErrorCode);
      assert.equal(out.lastErrorMessage, existing.lastErrorMessage);
      assert.equal(out.coreErrorCode, existing.coreErrorCode);
      assert.equal(out.note, existing.note);
      assert.equal(out.lastCommandReceipts.length, 1, 'the UI can still reclaim the acknowledged command');
      assert.equal(out.lastCommandReceipts[0].seq, 7);
      assert.equal(out.lastHandledCmdSeq, 7);
      assert.equal(out.updatedAtMs, existing.updatedAtMs, 'late receipts keep the error timestamp for event deduplication');
      assert.ok(out.lastCommandReceipts[0].handledAtMs > existing.updatedAtMs);
      assert.ok(events.some(([code]) => code === VPN_EVENT_CODE_ERROR), 'a failure stays an error notification');
      assert.equal(events.some(([code]) => code === VPN_EVENT_CODE_RECOVERY), false, 'a failure is not announced as recovery');
    }
  });

  it('another generation, or a state that is not a failure, still gets the fresh snapshot as before', () => {
    const { ConnectionState, ExtensionLifecycleState, Stage1ProbePhase } = ProbeModels;
    const olderFailure = snapshot(4, ExtensionLifecycleState.ERROR, Stage1ProbePhase.ERROR, ConnectionState.FAILED, {
      lastErrorCode: 1
    });
    const a = makeExtension(5, olderFailure);
    a.ext.persistReceiptsSnapshotWhenNotRunning('critical_queue_receipts_updated');
    assert.equal(a.saved[0].generation, 5);
    assert.equal(a.saved[0].connectionStateMirror, ConnectionState.CONNECTING);
    assert.equal(a.saved[0].lifecycleState, ExtensionLifecycleState.CREATED);
    assert.equal(a.saved[0].lastCommandReceipts.length, 1);
    assert.ok(a.events.some(([code]) => code === VPN_EVENT_CODE_RECOVERY));

    const connecting = snapshot(5, ExtensionLifecycleState.CREATED, Stage1ProbePhase.REQUESTING_AUTH, ConnectionState.CONNECTING);
    const b = makeExtension(5, connecting);
    b.ext.persistReceiptsSnapshotWhenNotRunning('critical_queue_receipts_updated');
    assert.equal(b.saved[0].connectionStateMirror, ConnectionState.CONNECTING);
    assert.equal(b.saved[0].note, 'critical_queue_receipts_updated');

    const destroying = makeExtension(5, cases0());
    destroying.ext.destroying = true;
    destroying.ext.persistReceiptsSnapshotWhenNotRunning('x');
    assert.equal(destroying.saved.length, 0, 'nothing is written while the extension is going away');

    function cases0() {
      return snapshot(5, ExtensionLifecycleState.ERROR, Stage1ProbePhase.ERROR, ConnectionState.FAILED);
    }
  });
});
