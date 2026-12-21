// Distinguish same-timestamp ordering from genuinely stale offline evidence. No delay or real network.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { create } from './failover.integration.test.mjs';

for(const ms of [0,1,120001]){
  test('timing offline check first, live restoration after '+ms+' ms, once',async t=>{
    t.mock.timers.enable({apis:['Date'],now:1_000_000});
    const h=create();
    h.network('netLost',7);
    assert.equal(h.ctrl.isPhysicalNetworkAvailable(),false);
    const result=await h.ctrl.runAuthorizedEndToEndVerify('',true,'primary');
    assert.equal(result.status,'OFFLINE_PHYSICAL');
    h.terminal();assert.equal(h.starts.length,0);
    t.mock.timers.tick(ms);
    h.network('netAvailable',8);h.push();h.push();h.wake();await h.settle();
    t.diagnostic(JSON.stringify({gapMs:ms,status:h.policy.getStatus(Date.now()).stateCode,starts:h.starts.length,attempts:h.attempts.length}));
    assert.equal(h.starts.length,1);assert.equal(h.attempts.length,1);
  });
}
