// Offline only. Node 24. Uses real extension method bodies and synthetic events from the local test.
import {readFileSync} from 'node:fs';
import {resolve} from 'node:path';
import {pathToFileURL} from 'node:url';
const test=resolve(process.argv[2]??'.','tests/stage2/screen_off_transfer.test.mjs');
const src=readFileSync(test,'utf8');
const fixture=(src.slice(0,src.indexOf('function firstCheck('))+src.slice(src.indexOf('function start(args='),src.indexOf("test('extension keeps edge cooldown"))).replaceAll('import.meta.url',JSON.stringify(pathToFileURL(test).href))+'\nexport {start};';
const {start}=await import('data:text/javascript;base64,'+Buffer.from(fixture).toString('base64'));
const count=(s,fn)=>{
  const before=s.state(),changes=s.updates.length;
  fn();
  const after=s.state();
  return {reads:after.reads-before.reads,snapshots:after.snapshots-before.snapshots,commands:s.updates.length-changes,mode:after.mode,due:after.due};
};
for(const lowPower of [true,false]){
 for (const event of ['POWER','OFF','ON','THERMAL','pair','mixed']){
   const s=start({lowPower,stream:false});s.advance(8000);
   const out=count(s,()=>{
     for(let i=0;i<1000;i++){
       if(event==='pair'){s.power(601);s.temp(0);}
       else if(event==='mixed'){s.screenOffAgain();s.power(601);s.temp(0);}
       else if(event==='ON')s.wake();
       else s.observer(null,{event});
     }
   });
   console.log(JSON.stringify({lowPower,event,...out}));
 }
}
export {start,count};
