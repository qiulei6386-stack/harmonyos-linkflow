import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { it } from 'node:test';

// Load the production coordinator and its state enum without writing transpiled files.
const root = new URL('../../app/entry/src/main/ets/', import.meta.url);
function asModule(file, modelsUrl = '') {
  const source = readFileSync(new URL(file, root), 'utf8');
  const js = stripTypeScriptTypes(source, { mode: 'transform' });
  return 'data:text/javascript;base64,' + Buffer.from(js.replace('../common/ProbeModels', modelsUrl)).toString('base64');
}
const models = asModule('common/ProbeModels.ets');
const { ConnectionState: State } = await import(models);
const { ProfileSwitchCoordinator } = await import(asModule('core/ProfileSwitchCoordinator.ets', models));

for (const [reason, expected, restoreFails] of [
  ['user_cancelled', 'A', false],
  ['candidate_removed', 'A', false],
  ['manual_select', 'C', false],
  ['candidate_removed', 'B', true]
]) {
  it(`B times out, then ${reason} during cleanup leaves ${expected} selected without reconnecting`, async () => {
    let selected = 'A';
    let state = State.CONNECTED;
    let cancelled = false;
    const launches = [];
    const writes = [];
    const cleanupStarted = Promise.withResolvers();
    const cleanupFinished = Promise.withResolvers();
    const attempt = () => ({ state, errorCode: '', errorMessage: '' });
    const pending = ProfileSwitchCoordinator.switchProfile('B', {
      getCurrentState: () => state,
      getSelectedProfileId: () => selected,
      validateCandidateProfile: () => ({ ok: true, errorMessage: '' }),
      selectProfile(id) {
        writes.push(id);
        if (restoreFails && id === 'A') return false;
        selected = id;
        return true;
      },
      disconnectCurrent: async () => (state = State.DISCONNECTED),
      async connectProfile(id) {
        launches.push(id);
        state = State.CONNECTING;
        return attempt();
      },
      async awaitConnectSettlement(id, timeoutMs) {
        assert.equal(id, 'B');
        assert.equal(timeoutMs, 15000);
        return attempt(); // Deadline elapsed while B was still connecting.
      },
      async cleanupAttempt() {
        state = State.DISCONNECTING;
        cleanupStarted.resolve();
        await cleanupFinished.promise;
        return (state = State.DISCONNECTED);
      },
      isCancelled: () => cancelled,
      getCancelReason: () => reason
    });

    await Promise.race([cleanupStarted.promise, pending]);
    assert.equal(state, State.DISCONNECTING);
    assert.equal(selected, 'B');
    cancelled = true;
    if (reason === 'manual_select') selected = 'C';
    cleanupFinished.resolve();
    const result = await pending;
    assert.equal(result.cancelled, true);
    assert.equal(result.finalState, State.DISCONNECTED);
    assert.equal(result.errorCode, restoreFails ? 'ERR_CANCEL_RESTORE_SELECT_FAILED' : `ERR_SWITCH_CANCELLED:${reason}`);
    assert.equal(result.rollbackSelectFailed, restoreFails);
    assert.equal(result.activeProfileId, expected);
    assert.equal(selected, expected);
    assert.deepEqual(writes, expected === 'C' ? ['B'] : ['B', 'A']);
    assert.deepEqual(launches, ['B']);
  });
}
