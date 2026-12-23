// Keep-alive regression: once a session is established, the extension's own L2/L3 recovery reuses the
// in-memory config, so ERR_CONFIG_MISSING for that same generation can only come from a NEW extension
// instance the system restarted. That instance cannot reload the handoff file (erased after first use);
// only the UI can stage it again. The controller must hand this to its bounded auto-recovery instead of
// failing terminally while auto-reconnect is on. A missing config on a first start stays terminal.
// Synthetic state only: no device, node, credential or network access.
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
let StateMachineMod;
let ReconnectPolicyMod;
let RetrySchedulerMod;
let ReconcilerMod;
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

function extractMethod(relPath, name, globals) {
  const stripped = stripTypeScriptTypes(fs.readFileSync(path.join(ETS_ROOT, relPath), 'utf8'), { mode: 'transform' });
  // Type stripping also removes accessibility modifiers, so the method starts at its bare name.
  const match = new RegExp(`\\n\\s*(?:(?:public|private|protected)\\s+)?(?:async\\s+)?${name}\\s*\\(`).exec(stripped);
  if (!match) {
    throw new Error(`Method ${name} not found in ${relPath}`);
  }
  const braceStart = stripped.indexOf('{', match.index + match[0].length);
  let depth = 0;
  let inStr = null;
  let inLine = false;
  let inBlock = false;
  let endIdx = -1;
  for (let i = braceStart; i < stripped.length; i++) {
    const ch = stripped[i];
    const next = stripped[i + 1];
    if (inLine) { if (ch === '\n') inLine = false; continue; }
    if (inBlock) { if (ch === '*' && next === '/') { inBlock = false; i++; } continue; }
    if (inStr) { if (ch === '\\') { i++; continue; } if (ch === inStr) inStr = null; continue; }
    if (ch === '/' && next === '/') { inLine = true; i++; continue; }
    if (ch === '/' && next === '*') { inBlock = true; i++; continue; }
    if (ch === "'" || ch === '"' || ch === '`') { inStr = ch; continue; }
    if (ch === '{') {
      depth++;
    } else if (ch === '}') {
      depth--;
      if (depth === 0) { endIdx = i; break; }
    }
  }
  if (endIdx < 0) {
    throw new Error(`Unclosed method ${name} in ${relPath}`);
  }
  const body = stripped.slice(match.index, endIdx + 1).replace(/^\s*(?:public|private|protected)\s+/, '');
  const factory = new Function(...Object.keys(globals), `return class Extracted {\n${body}\n};`);
  return factory(...Object.values(globals));
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-ext-restart-config-missing-'));
  const done = new Set();
  for (const rel of [
    'common/ProbeModels.ets',
    'common/VpnStateReconciler.ets',
    'core/ConnectionStateMachine.ets',
    'core/ReconnectPolicy.ets',
    'core/RetryScheduler.ets'
  ]) {
    transpileClosure(rel, tmpDir, done);
  }
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  ProbeModels = await load('common/ProbeModels.mjs');
  ReconcilerMod = await load('common/VpnStateReconciler.mjs');
  StateMachineMod = await load('core/ConnectionStateMachine.mjs');
  ReconnectPolicyMod = await load('core/ReconnectPolicy.mjs');
  RetrySchedulerMod = await load('core/RetryScheduler.mjs');
  ControllerClass = extractMethod('core/ConnectionController.ets', 'reconcileIntoStateMachine', {
    ConnectionState: ProbeModels.ConnectionState,
    DesiredVpnAction: ProbeModels.DesiredVpnAction,
    ExtensionLifecycleState: ProbeModels.ExtensionLifecycleState,
    Stage1ProbePhase: ProbeModels.Stage1ProbePhase,
    SystemVpnActiveCheck: ProbeModels.SystemVpnActiveCheck,
    VpnDestroyResult: ProbeModels.VpnDestroyResult,
    VpnStateReconciler: ReconcilerMod.VpnStateReconciler
  });
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

function buildHarness(opts) {
  const sm = new StateMachineMod.ConnectionStateMachine();
  const rp = new ReconnectPolicyMod.ReconnectPolicy();
  const retries = [];
  const ctrl = new ControllerClass();
  ctrl.stateMachine = sm;
  ctrl.reconnectPolicy = rp;
  ctrl.retryScheduler = new RetrySchedulerMod.RetryScheduler();
  ctrl.connectWatchdog = new RetrySchedulerMod.RetryScheduler();
  ctrl.rebuildGate = null;
  ctrl.activeScopeTracker = { clear: () => {}, reconcileFromRuntime: () => {} };
  ctrl.telemetry = { recordDisconnect: () => {}, recordMarker: () => {}, recordAuthDenied: () => {} };
  ctrl.activeExtensionGeneration = 10;
  ctrl.activeRequestId = 'req_10';
  ctrl.outageStartedMs = 0;
  ctrl.autoReconnectEnabled = opts.autoReconnect;
  ctrl.reattachVerificationPending = false;
  ctrl.scheduleBoundedRetry = (delayMs, reason) => retries.push({ delayMs, reason });

  rp.setAutoReconnectEnabled(opts.autoReconnect);
  rp.onUserStartRequested();
  const gen = sm.beginConnecting('req_10', 'connect', 1000);
  ctrl.activeCtrlGeneration = gen;
  if (opts.established) {
    sm.confirmConnected(gen, 42, true, true, 'connected', 1010);
    rp.onConnectedSucceeded();
  }

  const ui = ProbeModels.createDefaultUiControlState();
  ui.desiredAction = ProbeModels.DesiredVpnAction.START;
  ui.generation = 10;
  ui.requestId = 'req_10';
  ui.phase = opts.established ? ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE : ProbeModels.Stage1ProbePhase.REQUESTING_AUTH;
  ui.connectionStateMirror = opts.established ? ProbeModels.ConnectionState.CONNECTED : ProbeModels.ConnectionState.CONNECTING;
  ui.updatedAtMs = 2000;

  // What a freshly created extension instance writes when its handoff config is gone.
  const ext = ProbeModels.createDefaultExtensionSnapshot();
  ext.generation = 10;
  ext.requestId = 'req_10';
  ext.lifecycleState = ProbeModels.ExtensionLifecycleState.ERROR;
  ext.phase = ProbeModels.Stage1ProbePhase.ERROR;
  ext.connectionStateMirror = ProbeModels.ConnectionState.FAILED;
  ext.extensionAlive = false;
  ext.lastErrorCode = -2002;
  ext.coreErrorCode = 'ERR_CONFIG_MISSING';
  ext.lastErrorMessage = 'Missing sing-box config JSON in sandbox for Stage 2 session.';
  ext.updatedAtMs = 3000;

  const vpn = ReconcilerMod.VpnStateReconciler.reconcile(ui, ext, ProbeModels.SystemVpnActiveCheck.UNAVAILABLE);
  assert.equal(vpn.phase, ProbeModels.Stage1ProbePhase.ERROR);
  assert.equal(vpn.coreErrorCode, 'ERR_CONFIG_MISSING');
  return { ctrl, sm, retries, vpn, ext };
}

describe('Extension restarted by the system after the session was established', () => {
  it('hands a missing handoff config to bounded auto-recovery instead of failing terminally', () => {
    const h = buildHarness({ established: true, autoReconnect: true });
    assert.equal(h.sm.getState(), ProbeModels.ConnectionState.CONNECTED);

    h.ctrl.reconcileIntoStateMachine(h.vpn, h.ext);

    assert.equal(h.sm.getState(), ProbeModels.ConnectionState.RETRYING, 'an established session must be rebuilt, not left down');
    assert.equal(h.retries.length, 1, 'exactly one bounded UI rebuild is scheduled');
    assert.equal(h.retries[0].reason, 'core_error:ERR_CONFIG_MISSING');
    assert.ok(h.retries[0].delayMs >= 0);

    // The same persisted error must not schedule a second rebuild on the next sync.
    h.ctrl.reconcileIntoStateMachine(h.vpn, h.ext);
    assert.equal(h.retries.length, 1);
  });

  it('keeps a missing config on a first start terminal (nothing was ever established)', () => {
    const h = buildHarness({ established: false, autoReconnect: true });
    assert.equal(h.sm.getState(), ProbeModels.ConnectionState.CONNECTING);

    h.ctrl.reconcileIntoStateMachine(h.vpn, h.ext);

    assert.equal(h.sm.getState(), ProbeModels.ConnectionState.FAILED);
    assert.equal(h.retries.length, 0);
  });

  it('never rebuilds on its own when auto-reconnect is off', () => {
    const h = buildHarness({ established: true, autoReconnect: false });

    h.ctrl.reconcileIntoStateMachine(h.vpn, h.ext);

    assert.equal(h.sm.getState(), ProbeModels.ConnectionState.FAILED);
    assert.equal(h.retries.length, 0);
  });
});
