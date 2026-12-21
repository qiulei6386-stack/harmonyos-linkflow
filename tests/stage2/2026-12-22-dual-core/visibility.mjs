// Trusted local source, simulated platform boundaries, no device, network or real-time waiting.
import {stripTypeScriptTypes as strip} from 'node:module'
import {readFileSync} from 'node:fs'
import {resolve} from 'node:path'
import assert from 'node:assert/strict'
const root=resolve(process.argv[2]??'.','app/entry/src/main/ets')
const read = name=> readFileSync(resolve(root,name+'.ets'),'utf8')
const ts = s=>strip(s,{mode:'transform'})
const mod=name=>import('data:text/javascript;base64,'+Buffer.from(ts(read(name))).toString('base64'))
const {ConnectionState}=await mod('common/ProbeModels')
const {PowerPolicyEngine}=await mod('core/PowerPolicyEngine')
function methods(file,names,env){
 const lines=read(file).split('\n')
 const body=names.map(name=>{
  const start=lines.findIndex(l=>/^  (private |public )?\w+\(/.test(l)&&l.includes(' '+name+'('))
  const end=lines.indexOf('  }',start)
  assert(start>=0&&end>start,file+' '+name)
  return lines.slice(start,end+1).join('\n')
 }).join('\n')
 const code=ts('class RealMethods {\n'+body+'\n}')
 return Function(...Object.keys(env),code+'\nreturn RealMethods')(...Object.values(env))
}
const noop=()=>{}
const fail=()=>assert.fail('unexpected timer')
const Controller=methods('core/ConnectionController',['onVisibilityChanged','onPowerSampled','evaluateAndNotifyPowerPolicy','dispose'],{ConnectionState,PowerPolicyEngine,setTimeout:fail,setInterval:fail})
const UI=methods('pages/Index',['clientHide','aboutToDisappear'],{EntryAbility:{setWindowPrivacyMode:noop},HarmonyAppVisibilityService:{cancelPendingRefresh:noop},setInterval:fail,setTimeout:fail})
for (const allow of [true,false]) for(const state of ['CONNECTED','RETRYING','CONNECTING']){
 let stops=0,commands=[],refreshes=0
 const bridge={setLogFlushIntervalMs:noop,flushPendingEvents:noop,loadExtensionSnapshot(){return {extensionAlive:true,coreRunning:true,tunFd:7}}}
 const service={getBridge(){return bridge},setNetworkEventHook:noop,unsubscribeExtensionState:noop,dispose:noop}
 const ctrl=Object.assign(new Controller(),{allowBackgroundRun:allow,lastFormalMode:true,activeStage2Mode:true,lowPowerModeEnabled:true,userBaseMemLimitMb:32,allowFreeOsMemoryOnDrop:true,
 telemetry:{updatePowerSnapshot:noop,recordMarker:noop},stateMachine:{getState:()=>state},stopSession(){stops++},rateTracker:{getLatest:()=>({sampledAtMs:0})},reconnectPolicy:{isNetworkAvailable:()=>true},
 persistRuntimePreferencePatch:()=>true,getTargetExtensionGeneration:()=>9,sendRuntimeCommand(c){commands.push(c);return true},probeService:service,
 invalidateInFlightVerification:noop,clearPendingRecoveryCommand:noop,retryScheduler:{dispose:noop},connectWatchdog:{dispose:noop},rebuildGate:null})
 const ui=Object.assign(new UI(),{uiVisible:true,withdrawing:false,trafficStore:null,controller:ctrl,probeService:service,lifecycle:{detach:noop},stopForegroundDisplayTimer(){refreshes++},
 cancelActiveBatchLatencyTest:noop,cancelActiveSmartNodeSelection:noop,autoRefreshCoordinator:{cancelAll:noop},syncBackgroundQuickSurfaceFromController:noop,
 lastPowerSnap:{isScreenActive:true,powerMode:600,thermalLevel:0}})
 ui.clientHide()
 const decision=ctrl.onPowerSampled({...ui.lastPowerSnap,isScreenActive:false},false)
 ui.aboutToDisappear()
 assert.equal(stops,allow?0:1)
 assert.equal(refreshes,2)
 assert.equal(decision.uiPollingEnabled,false)
 assert(commands.length>0&&commands.every(c=>c==='UPDATE_POWER_MODE'))
 console.log(JSON.stringify({state,allowBackgroundRun:allow,stops,commands,decision}))
}
