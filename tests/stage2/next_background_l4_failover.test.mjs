// Risk 2: the VPN extension gives up on the same node (L4) while the app page is in the background.
// The extension pushes its failure snapshot; the page's state hook runs the background sync, not the
// foreground one. The failover decision must still be made there, by the same policy (enabled, pinned,
// stopped, authorisation revoked, privacy withdrawn, network, background allowed), switch at most once,
// and the wake-up sync must not switch a second time.
// Real Index methods (background sync, failover evaluation) and the real NodeFailoverPolicy; the
// automatic switch itself is a stub that does what the real one does first (beginSwitch, synchronously).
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
let FailoverMod;
let HarnessMod;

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

function extractBalancedMethod(src, signaturePrefix) {
  const idx = src.indexOf(signaturePrefix);
  assert.ok(idx >= 0, `Method signature not found: ${signaturePrefix}`);
  let inSingle = false;
  let inDouble = false;
  let inTemplate = false;
  let inLineComment = false;
  let inBlockComment = false;
  let parenDepth = 0;
  let seenParen = false;
  let bodyStart = -1;
  let depth = 0;
  for (let i = idx; i < src.length; i++) {
    const ch = src[i];
    const next = i + 1 < src.length ? src[i + 1] : '';
    if (inLineComment) { if (ch === '\n') inLineComment = false; continue; }
    if (inBlockComment) { if (ch === '*' && next === '/') { inBlockComment = false; i += 1; } continue; }
    if (inSingle) { if (ch === '\\') i += 1; else if (ch === "'") inSingle = false; continue; }
    if (inDouble) { if (ch === '\\') i += 1; else if (ch === '"') inDouble = false; continue; }
    if (inTemplate) { if (ch === '\\') i += 1; else if (ch === '`') inTemplate = false; continue; }
    if (ch === '/' && next === '/') { inLineComment = true; i += 1; continue; }
    if (ch === '/' && next === '*') { inBlockComment = true; i += 1; continue; }
    if (ch === "'") { inSingle = true; continue; }
    if (ch === '"') { inDouble = true; continue; }
    if (ch === '`') { inTemplate = true; continue; }
    if (bodyStart < 0) {
      if (ch === '(') { parenDepth += 1; seenParen = true; } else if (ch === ')') { parenDepth -= 1; } else if (ch === '{' && seenParen && parenDepth === 0) { bodyStart = i; depth = 1; }
    } else if (ch === '{') {
      depth += 1;
    } else if (ch === '}') {
      depth -= 1;
      if (depth === 0) {
        return src.slice(idx, i + 1);
      }
    }
  }
  throw new Error(`Unclosed method for ${signaturePrefix}`);
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-next-bg-l4-'));
  const done = new Set();
  transpileClosure('common/ProbeModels.ets', tmpDir, done);
  transpileClosure('core/NodeFailoverPolicy.ets', tmpDir, done);
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  FailoverMod = await import(pathToFileURL(path.join(tmpDir, 'core/NodeFailoverPolicy.mjs')).href);
  const src = readEts('pages/Index.ets');
  const names = ['private syncBackgroundQuickSurfaceFromController(', 'private evaluateNodeFailover('];
  // Present only once the background decision exists; without it the sync simply never decides.
  for (const optional of ['private evaluateNodeFailoverInBackground(', 'private decideNodeFailover(']) {
    if (src.includes(optional)) {
      names.push(optional);
    }
  }
  const methods = names.map((n) => extractBalancedMethod(src, n)).join('\n\n');
  const js = stripTypeScriptTypes(`export class BgHarness {\n${methods}\n}`, { mode: 'transform' });
  const modPath = path.join(tmpDir, 'bg_harness.mjs');
  fs.writeFileSync(modPath, `import { ConnectionState } from './common/ProbeModels.mjs';\n${js}`, 'utf8');
  HarnessMod = await import(pathToFileURL(modPath).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

function wire({ enabled = true, pinned = false, armed = true, online = true, stopped = false, allowBackgroundRun = true,
  state = 'FAILED', errorCode = 'ERR_RECOVERY_TERMINAL_L4', manuallyStopped = false } = {}) {
  const S = ProbeModels.ConnectionState;
  const policy = new FailoverMod.NodeFailoverPolicy(() => true);
  policy.updateSettings({ enabled, candidateProfileIds: ['node_b'], pinned });
  if (armed) {
    policy.onUserStarted(1);
  }
  if (stopped) {
    policy.onUserStopped(2);
  }
  const net = { online };
  const snap = { state: S[state], errorCode, generation: 3, errorMessage: '' };
  const switches = [];
  const cancels = [];
  const idx = new HarnessMod.BgHarness();
  Object.assign(idx, {
    uiVisible: false,
    withdrawing: false,
    isSwitchingProfile: false,
    isBusy: false,
    isStoppingBusy: false,
    isPhysicalOnline: true,
    connState: S.CONNECTED,
    isVerifyingConnection: false,
    connectedDurationMs: 0,
    appliedSplitSnapshot: { tag: 'running' },
    appliedSplitResolution: { tag: 'running' },
    activeRulePackContext: null,
    activeServiceGroupsDoc: null,
    activePrimaryProfileId: 'node_a',
    activeRunningClashGroupName: '',
    activeRunningClashGroupSummary: '',
    splitResolution: {},
    scopeSyncStatus: {},
    failoverSettings: { enabled, candidateProfileIds: ['node_b'], pinned },
    settingsSnap: { allowBackgroundRun },
    nodeFailoverPolicy: policy,
    profileStore: { getSelectedProfileId: () => 'node_a' }
  });
  idx.controller = {
    syncOrReadStateForUi: () => snap,
    getTelemetrySnapshot: () => ({ continuousTunnelUptimeMs: 0 }),
    isReattachVerificationPending: () => false,
    getScopeSyncStatus: () => ({}),
    isPhysicalNetworkAvailable: () => net.online,
    isManuallyStoppedOrRevoked: () => manuallyStopped,
    getLastEndToEndEvidence: () => ({ status: 'UNTESTED', latencyMs: -1, checkedAtMs: 0, usedDirectFallback: false, detail: '' })
  };
  idx.updateQuickSurfaceStatusText = () => {};
  idx.refreshNodeFailoverView = () => {};
  idx.lastFailoverBlueprint = { tag: 'running' };
  // A disconnect or revocation cancels whatever switch is still running (stubbed: recorded only).
  idx.cancelAnyInFlightSwitch = (reason) => {
    cancels.push(reason);
    policy.cancelPendingSwitch();
  };
  // The real runAutomaticFailover calls beginSwitch synchronously before its first await.
  idx.runAutomaticFailover = async (targetProfileId, reasonCode) => {
    const token = policy.beginSwitch('node_a', targetProfileId, reasonCode, Date.now());
    switches.push({ targetProfileId, reasonCode, token });
  };
  const wake = () => idx.evaluateNodeFailover(snap, {
    endToEnd: { status: 'UNTESTED', latencyMs: -1, checkedAtMs: 0, usedDirectFallback: false, detail: '' }
  });
  return { idx, switches, cancels, net, snap, wake, policy };
}

describe('Risk 2: same-node recovery exhausted while the page is in the background', () => {
  it('the background sync decides the failover once; repeated pushes and the wake-up do not switch again', () => {
    const c = wire();
    c.idx.syncBackgroundQuickSurfaceFromController(false, true);
    assert.equal(c.switches.length, 1, 'the background push reaches the failover decision');
    assert.equal(c.switches[0].targetProfileId, 'node_b');
    assert.equal(c.switches[0].reasonCode, 'SWITCH_RECOVERY_EXHAUSTED');
    c.idx.syncBackgroundQuickSurfaceFromController(false, true);
    c.idx.syncBackgroundQuickSurfaceFromController(true, false);
    c.idx.uiVisible = true;
    c.wake();
    assert.equal(c.switches.length, 1, 'still one switch after more pushes and the wake-up sync');
  });

  it('pinned, disabled, stopped by the user, authorisation revoked or privacy withdrawn: no switch', () => {
    const cases = [
      ['pinned', wire({ pinned: true })],
      ['disabled', wire({ enabled: false })],
      ['stopped', wire({ stopped: true })],
      ['revoked', wire({ state: 'ACTION_REQUIRED', errorCode: 'AUTH_DENIED' })],
      ['cold start (never ran here)', wire({ armed: false })]
    ];
    const withdrawn = wire();
    withdrawn.idx.withdrawing = true;
    cases.push(['privacy withdrawn', withdrawn]);
    for (const [label, c] of cases) {
      c.idx.syncBackgroundQuickSurfaceFromController(false, true);
      c.wake();
      assert.equal(c.switches.length, 0, label);
    }
    // Revoked in the background: any running switch is cancelled and the running blueprint dropped, so
    // nothing can later reconnect with it.
    const revoked = cases.find(([label]) => label === 'revoked')[1];
    assert.deepEqual(revoked.cancels, ['auth_revoked']);
    assert.equal(revoked.idx.lastFailoverBlueprint, null);
    // Manual disconnect seen first in the background: same.
    const manual = wire({ manuallyStopped: true, stopped: true });
    manual.idx.syncBackgroundQuickSurfaceFromController(false, true);
    manual.wake();
    assert.equal(manual.switches.length, 0);
    assert.deepEqual(manual.cancels, ['manual_stop_or_revoked']);
    assert.equal(manual.idx.lastFailoverBlueprint, null);
    // Stopped from outside the page (notification card): only the controller knows, the page's policy
    // is still armed. The late FAILED/L4 must not even enter the automatic switch, in either sync.
    const armed = wire({ manuallyStopped: true });
    armed.idx.syncBackgroundQuickSurfaceFromController(false, true);
    armed.idx.uiVisible = true;
    armed.wake();
    assert.equal(armed.switches.length, 0, 'runAutomaticFailover is never entered');
    assert.notEqual(armed.policy.getStatus(Date.now()).stateCode, 'SWITCH_IN_FLIGHT');
  });

  it('a switch claimed in the background is not repeated by a late push of the old failure', () => {
    const c = wire();
    c.idx.syncBackgroundQuickSurfaceFromController(false, true);
    assert.equal(c.switches.length, 1);
    // The switch finishes (backup connected) and the cooldown starts.
    assert.equal(c.policy.completeSwitch(c.switches[0].token, true, 'node_b', '', Date.now()), true);
    // A late push still carrying the old FAILED / L4 snapshot arrives, then the wake-up sync.
    c.idx.syncBackgroundQuickSurfaceFromController(false, true);
    c.idx.uiVisible = true;
    c.wake();
    assert.equal(c.switches.length, 1, 'cooldown: a stale failure never causes a second switch');
  });

  it('offline: waits; the network coming back switches once, later syncs do not repeat it', () => {
    const c = wire({ online: false });
    c.idx.syncBackgroundQuickSurfaceFromController(false, true);
    assert.equal(c.switches.length, 0, 'no switch while offline');
    c.net.online = true;
    c.idx.syncBackgroundQuickSurfaceFromController(false, true);
    assert.equal(c.switches.length, 1, 'one switch once the network is back');
    c.idx.syncBackgroundQuickSurfaceFromController(false, true);
    c.wake();
    assert.equal(c.switches.length, 1);
  });

  it('background not allowed by the user: no background switch; the wake-up decides it once', () => {
    const c = wire({ allowBackgroundRun: false });
    c.idx.syncBackgroundQuickSurfaceFromController(false, true);
    assert.equal(c.switches.length, 0, 'the user did not allow background work');
    c.idx.uiVisible = true;
    c.wake();
    assert.equal(c.switches.length, 1, 'decided on wake-up instead');
    c.wake();
    assert.equal(c.switches.length, 1);
  });

  it('the real automatic switch claims the decision before it awaits anything (what the stub relies on)', () => {
    const src = readEts('pages/Index.ets');
    const body = extractBalancedMethod(src, 'private async runAutomaticFailover(');
    const begin = body.indexOf('this.nodeFailoverPolicy.beginSwitch(');
    const firstAwait = body.indexOf('await ');
    assert.ok(begin > 0);
    assert.ok(firstAwait < 0 || begin < firstAwait);
  });
});
