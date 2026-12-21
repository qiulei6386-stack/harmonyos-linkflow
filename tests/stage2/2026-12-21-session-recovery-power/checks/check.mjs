// Execute with node check.mjs PATH_TO_PROJECT
import {probe} from './repro.mjs';
const plans=[
 ['control',['normal','offline','offline_late','offline_pause_drain','offline_pause_drain_more']],
 ['stop',['stop','stop_late','offline_pause_stop','offline_pause_drain_stop','offline_pause_drain_stop_late']],
 ['disable',['disable','disable_hang','offline_disable','offline_pause_disable','offline_pause_drain_disable']],
 ['toggle',['toggle','offline_pause_drain_toggle']],
 ['protect',['protect_stop','protect_stop_late','protect_disable','protect_disable_hang','protect_toggle']],
 ['post',['offline_pause_post_disable','offline_pause_post_toggle']]
];
const totals={};let failed=0,ran=0;
for(const [kind,modes] of plans) {
 const group=totals[kind]={passed:0,count:0};
 for(const mode of modes)for(const settle of ['protect','post'].includes(kind)?['success']:['success','failure'])for(const lag of mode.includes('disable')?[false,true]:[false]){
   const result=await probe(mode,settle,lag);
   const {end,events,coreCalls,pub}=result;
   const [state,code,destruct,mark,pref,stage,want,enabled,rebuilds,jobs]=end;
   const flags=[];const check=(ok,why)=>{if(!ok)flags.push(why);};
   const shouldConnect=kind==='control'&&settle==='success';
   check(events.filter(t=>t==='create').length===Number(shouldConnect),'create');
   check(coreCalls.filter(t=>t===33).length===Number(shouldConnect),'startCore');
   check(!jobs,'jobs');
   if(mode.includes('stop'))check(!pub.includes(5),'afterStopError');
   else {
     check(state!=='RETRYING'&&!mark,'staleSnapshot');
     if(shouldConnect)check(state==='CONNECTED'&&stage==='AWAITING_VERIFICATION','noConnect');
     if(mode.includes('disable'))check(pref===false&&enabled===false,'stalePref');
     if(settle==='failure')check(destruct==='FAILED'&&code==='ERR_VPN_DESTROY_FAILED','lostDestroyFailure');
   }
   group.count++;ran++;if(flags.length)failed++;else group.passed++;
   console.log(JSON.stringify({kind,flags,...result}));
 }
}
console.error(JSON.stringify({totals,ran,failed},null,1));process.exitCode=failed?1:0;
