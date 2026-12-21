// Keepalive and recovery without waste (ReconnectPolicy.ets, ConnectionController.ets):
// - retries back off exponentially to a ceiling and then stop; time offline pauses them with no timer and
//   consumes no attempt; the network's return starts one reconnect, and repeated events do not add more;
// - a manual stop, auto-recovery turned off, or a refused configuration (a mini-box refusal included) never
//   restarts anything;
// - a recovery or confirmed rebuild runs the session it repairs: the same core and the same rule pack
//   generation, whatever changed meanwhile.
// Synthetic events only; no timer runs.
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
let ReconnectPolicy;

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

// The brace-balanced block that opens at the first `{` at or after `needle`.
function blockAfter(src, needle) {
  const at = src.indexOf(needle);
  assert.ok(at >= 0, `missing: ${needle}`);
  const open = src.indexOf('{', at);
  let depth = 0;
  for (let i = open; i < src.length; i++) {
    if (src[i] === '{') {
      depth += 1;
    } else if (src[i] === '}') {
      depth -= 1;
      if (depth === 0) {
        return src.slice(open, i + 1);
      }
    }
  }
  assert.fail(`unbalanced block after: ${needle}`);
}

function connected() {
  const p = new ReconnectPolicy(5, 1500, 60000);
  p.onNetworkAvailable('WIFI', 101);
  assert.equal(p.onUserStartRequested().action, 'START_CONNECT');
  p.onConnectedSucceeded();
  return p;
}

describe('recovery without waste, on the session it repairs', () => {
  before(async () => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-recovery-plan-'));
    transpileClosure('core/ReconnectPolicy.ets', tmpDir, new Set());
    ReconnectPolicy = (await import(pathToFileURL(path.join(tmpDir, 'core/ReconnectPolicy.mjs')).href)).ReconnectPolicy;
  });

  after(() => {
    if (tmpDir) {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('backs off to a ceiling and then stops', () => {
    const p = connected();
    const delays = [];
    for (let i = 0; i < 5; i++) {
      const d = p.onCoreError('ERR_CORE_EXITED', true);
      assert.equal(d.action, 'SCHEDULE_RETRY');
      delays.push(d.delayMs);
    }
    assert.deepEqual(delays, [1500, 3000, 6000, 12000, 24000]);
    assert.equal(p.onCoreError('ERR_CORE_EXITED', true).action, 'FAIL_EXHAUSTED');
    assert.equal(p.isUserDesiringConnected(), false, 'nothing retries after the last attempt');
    assert.equal(p.onNetworkAvailable('WIFI', 101).action, 'NONE');

    const capped = new ReconnectPolicy(9, 1500, 10000);
    capped.onUserStartRequested();
    const big = [];
    for (let i = 0; i < 9; i++) {
      big.push(capped.onCoreError('ERR_CORE_EXITED', true).delayMs);
    }
    assert.ok(big.every((ms) => ms <= 10000), `ceiling: ${big}`);
  });

  it('pauses while offline without a timer and reconnects once when the network returns', () => {
    const p = connected();
    p.onCoreError('ERR_CORE_EXITED', true);
    const lost = p.onNetworkLost(101);
    assert.equal(lost.action, 'PAUSE_OFFLINE');
    assert.equal(lost.delayMs, -1, 'no wake-up is scheduled offline');
    for (let i = 0; i < 4; i++) {
      const d = p.onCoreError('ERR_CORE_EXITED', true);
      assert.equal(d.action, 'PAUSE_OFFLINE', 'errors while offline do not retry');
      assert.equal(d.delayMs, -1);
    }
    assert.equal(p.getAttemptCount(), 1, 'offline time consumes no attempt');
    assert.equal(p.onNetworkLost(0).action, 'PAUSE_OFFLINE', 'a repeated loss changes nothing');
    const back = p.onNetworkAvailable('CELLULAR', 202);
    assert.equal(back.action, 'START_CONNECT');
    assert.equal(back.attempt, 0);
    assert.equal(p.onNetworkAvailable('CELLULAR', 202).action, 'NOTIFY_CORE_NET_CHANGE', 'a repeated event starts nothing more');
    assert.equal(p.onNetworkSwitched('WIFI', 303).action, 'NOTIFY_CORE_NET_CHANGE', 'a switch refreshes sockets, not the session');
  });

  it('never restarts after a manual stop, with auto-recovery off, or on a refused configuration', () => {
    const stopped = connected();
    assert.equal(stopped.onUserManualStop().action, 'STOP_DISCONNECT');
    assert.equal(stopped.onNetworkLost(101).action, 'NONE');
    assert.equal(stopped.onNetworkAvailable('WIFI', 101).action, 'NONE');
    assert.equal(stopped.onCoreError('ERR_CORE_EXITED', true).action, 'NONE');

    const off = connected();
    off.setAutoReconnectEnabled(false);
    assert.equal(off.onCoreError('ERR_CORE_EXITED', true).action, 'FAIL_EXHAUSTED');
    const offline = connected();
    offline.setAutoReconnectEnabled(false);
    assert.equal(offline.onNetworkLost(101).action, 'NONE', 'no RETRYING while auto-recovery is off');
    assert.equal(offline.onNetworkAvailable('WIFI', 101).action, 'NOTIFY_CORE_NET_CHANGE');

    const refused = connected();
    const d = refused.onCoreError('ERR_CONFIG_INVALID', false);
    assert.equal(d.action, 'FAIL_EXHAUSTED', 'a mini-box refusal is not retried');
    assert.equal(refused.isUserDesiringConnected(), false);
    assert.equal(refused.onNetworkAvailable('WIFI', 101).action, 'NONE');
  });

  it('rebuilds and recovers the session on its own core and rule pack generation', () => {
    const ctrl = readEts('core/ConnectionController.ets');
    const start = blockAfter(ctrl, 'private async startStage2SessionInternal(');
    assert.match(start, /this\.resolveSessionRuleSource\(isAutoRecovery \|\| isConfirmedRebuild \|\| preserveRouting\)/);
    assert.match(start, /if \(isFormalClient && this\.sessionUsesMiniBox === true\)/, 'the core is the session one, not the current choice');
    assert.doesNotMatch(start, /this\.miniBoxChoice/);
    const resolve = blockAfter(ctrl, 'private resolveSessionRuleSource(');
    const keep = resolve.indexOf('if (sameSession && kept !== null)');
    const fresh = resolve.indexOf('this.sessionUsesMiniBox = this.miniBoxChoice');
    assert.ok(keep >= 0 && fresh > keep, 'only a new session takes the current core choice');
    assert.match(resolve.slice(keep, fresh), /pinGenerationForRunningSession\(kept\.generation\)[\s\S]*return kept;/);

    const holds = blockAfter(ctrl, 'public holdsSessionRuleFiles(): boolean');
    assert.match(holds, /state !== ConnectionState\.FAILED/, 'a refused start holds nothing');

    const index = readEts('pages/Index.ets');
    const choose = blockAfter(index, 'private chooseNetworkCore(');
    assert.match(choose, /this\.controller\.hasPendingConfirmedRebuild\(\)/, 'no core switch while a rebuild is pending');
  });
});
