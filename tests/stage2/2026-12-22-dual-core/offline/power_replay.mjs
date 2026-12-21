// Read only from a trusted LinkFlow checkout. We reuse the project's two
// in-memory platform fixtures against production ArkTS without editing the tree.
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import assert from 'node:assert/strict';

const testDir = path.resolve(process.argv[2], 'tests/stage2');
function source(file) {
  const fn = path.join(testDir,file);
  return readFileSync(fn,'utf8').replaceAll('import.meta.url',JSON.stringify(pathToFileURL(fn).href));
}
function before(s,anchor){const index=s.indexOf(anchor);assert(index>=0);return s.slice(0,index)}
function load(code){return import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'))}
const p=source('screen_off_transfer.test.mjs');
const {createSession}=await load(before(p,'function firstCheck(')+'export { createSession };');
for(const lowPower of [true,false]){
 for(const scenario of ['alreadyIdle','justStopped','trickle12Bps','sustainedThenStopped']){
   const s=createSession({lowPower, age:scenario==='alreadyIdle'?30000:5000,stream:['trickle12Bps','sustainedThenStopped'].includes(scenario)});
   const start=s.state();
   if(scenario==='alreadyIdle'){ assert.equal(start.mode,'screen_off');assert.deepEqual(start.due,[]); }
   if(scenario==='justStopped'){s.advance(8_000);assert.deepEqual(s.state().fired,[8_000]);}
   if(scenario==='trickle12Bps'){s.advance(268500);s.setRate(12);s.advance(568500);assert.deepEqual(s.state().fired,[8000,28500,88500,268500,568500]);}
   if(scenario==='sustainedThenStopped'){
     s.advance(180_000);assert.equal(s.state().mode,lowPower?'power_save':'screen_off_active');
     s.stop();s.advance(780000);
   }
   const quiet=s.state();
   s.idle();
   const after=s.state();
   s.wake();
   assert.equal(s.state().mode,lowPower?'power_save':'normal');
   assert.equal(s.state().due.length,0);
   console.log('LF '+JSON.stringify({kind:'power',lowPower,scenario,initialMode:start.mode,firstIdleAtMs:s.updates.find(x=>x.mode==='screen_off')?.at,
     checkTimesMs:quiet.fired,virtualIdleMs:after.at-quiet.at,metricsDelta:after.reads-quiet.reads,snapshotDelta:after.snapshots-quiet.snapshots,
     pendingTimerCount:after.due.length,onWake:s.state().mode}));
 }
}
const reattach=source('p0_state_cleanup_and_reattach_race.test.mjs');
const head=before(reattach,"describe('P0 #1");
const section=reattach.indexOf("describe('Foreground VPN ownership after abrupt extension exit without STOP");
assert(section>0);
const h=before(reattach.slice(section),"  for (const status of ['VPN_STILL_ACTIVE', 'UNAVAILABLE'])");
await load(head+h+`
  for(const age of [5000,181300,306540,8*3600*1000]) for(const [osResult,freshReply] of [['NO_VPN',false],['VPN_STILL_ACTIVE',false],['UNAVAILABLE',false],['VPN_STILL_ACTIVE',true]]){
    it("after " + age + "ms, " + osResult + " reply=" + freshReply, async()=>{
      const h=await connectedBeforeSleep(osResult,age);
      const c=h.controller;
      await h.service.refreshSnapshotWithSystemCheck();
      c.syncStateFromRuntime();
      if(freshReply){
        h.setExt({...h.getExt(),updatedAtMs:Date.now()});
        c.syncStateFromRuntime();
      }
      await h.clock.advanceBy(14000);
      const state=c.stateMachine.getState(),receipt=c.activeScopeTracker.getReceipt().active;
      const replay={kind:'attach',ageMs:age,osResult,freshReply,state,receipt,uiIntent:h.getUi().desiredAction,
        lifecycle:h.getExt().lifecycleState,pendingTimerCount:h.clock.activeCount(),historyEnds:h.getHistoryEnds(),osChecksAfterWake:h.getOsCalls()-1};
      console.log('LF '+JSON.stringify(replay));
      assert.equal(state,freshReply?'CONNECTED':osResult==='NO_VPN'?'DISCONNECTED':'ACTION_REQUIRED');
      assert.equal(receipt,freshReply);
      assert.equal(h.clock.activeCount(),0);
      if(osResult==='NO_VPN'){
        assert.equal(h.getUi().desiredAction,'NONE');
        assert.equal(h.getExt().tunFd,-1);
        assert.equal(h.getHistoryEnds(),1);
        assert.equal(c.reconnectPolicy.isUserDesiringConnected(),false);
      }
    });
  }
});
`);
