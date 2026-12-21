// Offline only. Reuse the test fixture and the actual extension code from the provided snapshot.
import { readFileSync } from 'node:fs';
import { resolve, join } from 'node:path';
import { pathToFileURL } from 'node:url';
const tree=resolve(process.argv[2] || process.env.LINKFLOW_SRC);
const sourceFile=join(tree,'tests/stage2/screen_off_transfer.test.mjs');
const text=readFileSync(sourceFile,'utf8');
const boundary=text.indexOf('function firstCheck(');
if(boundary<0) throw Error('Review fixture format');
const fixture=text.slice(0,boundary).replace('import.meta.url',JSON.stringify(pathToFileURL(sourceFile).href));
const tests=`
for (const lowPower of [false, true]) {
  test('12h of 12 B/s keepalive after active traffic, lowPower='+lowPower,t=>{
    const s=createSession({lowPower,stream:true});
    s.advance(268500);
    s.setRate(12);
    const before=s.state();
    s.advance(before.at+12*60*60*1000);
    const after=s.state();
    const totals={elapsedHours:12,checks:after.fired.length-before.fired.length,
      metrics:after.reads-before.reads,snapshots:after.snapshots-before.snapshots,
      pending:after.due.length,mode:after.mode};
    t.diagnostic(JSON.stringify(totals));
    assert.equal(totals.mode,'screen_off');
    assert.equal(totals.pending,0);
    assert.ok(totals.checks<=1 && totals.metrics<=2 && totals.snapshots<=1);
    s.wake();
    const woke=s.state();
    assert.equal(woke.due.length,0);
    assert.notEqual(woke.mode,'screen_off');
  });
  test('500 lock/wake cycles with cancelled callbacks and duplicate events, lowPower='+lowPower,t=>{
    const s=createSession({lowPower,stream:true});
    const old=[];
    let now=0;
    for(let i=0;i<500;i++) {
      const task=s.pendingCheck();
      old.push(task.fn);
      now+=500;
      s.advance(now);
      s.screenOffAgain();
      assert.equal(s.pendingCheck().due,task.due);
      s.wake();
      assert.deepEqual(s.state().due,[]);
      now+=500;
      s.advance(now);
      s.metrics();
      s.screenOffAgain();
      const ref=s.state();
      task.fn();
      assert.deepEqual(s.state(),ref);
    }
    s.wake();
    const awake=s.state();
    for(const stale of old.reverse()) stale();
    s.advance(now+600000);
    assert.deepEqual(s.state(),{...awake,at:now+600000});
    assert.deepEqual(awake.due,[]);
    t.diagnostic(JSON.stringify({cycles:500,lateCallbacks:1000,pending:awake.due.length}));
  });
}
`;
await import('data:text/javascript;base64,'+Buffer.from(fixture+'\n'+tests).toString('base64'));
