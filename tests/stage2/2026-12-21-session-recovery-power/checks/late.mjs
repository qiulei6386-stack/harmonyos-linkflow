// Exercises actual onDestroy twice around delayed STOP plus a burst of 20 offline / restored intervals.
import {probe} from './repro.mjs';
let n=0,failed=0;
for(const prefix of ['', 'offline_pause_drain_storm_'])for(const suffix of ['stop_destroyed_late','stop_late_endstop','stop_disable','stop_disable_late','stop_disable_late_endstop','control'])for(const settle of ['success','failure']){
 const mode=prefix+suffix;
 const {mid,end,events,coreCalls,pub}=await probe(mode,settle);
 const flags=[],check=(o,k)=>{if(!o)flags.push(k);};
 const good=suffix==='control'&&settle==='success',receipt=suffix.includes('destroyed')||suffix.includes('endstop');
 check(events.filter(t=>t==='create').length===Number(good),'unexpectedCreate');
 check(coreCalls.filter(t=>t===33).length===Number(good),'unexpectedStartCore');
 check(events.filter(t=>t==='destroy old').length===1,'duplicateDestroy');
 check(end[9]===0,'timersRemain');
 if(suffix!=='control')check(!pub.includes(5),'afterStopError');
 if(receipt) {
  check(end[2]===(settle==='success'?'SUCCEEDED':'FAILED'),'stopReceipt');
  check(pub.filter(e=>e===4).length===1,'stopCount');
 }
 console.log(JSON.stringify({mode,settle,flags,mid,end,events,coreCalls,pub}));
 n++;failed+=Number(!!flags.length);
}
console.error(JSON.stringify({n,failed}));process.exitCode=Number(!!failed);
