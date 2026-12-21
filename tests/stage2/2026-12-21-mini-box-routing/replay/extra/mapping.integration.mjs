// Offline synthetic snapshots. Run from project root via
// node --test --test-name-pattern='^matrix' replay/extra/mapping.integration.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { create, modules as M, generatedTerminal } from './failover.integration.test.mjs';

const blocks = {
  'authorisation': ['AUTH_DENIED','2203001','VPN_2203001','2203002','VPN_2203002','USER_CANCELLED','ERR_PRIVACY_DENIED'],
  'invalid profile or local config': ['ERR_CONFIG_INVALID','ERR_CONFIG_MISSING','ERR_CONFIG_PERSIST','ERR_PROFILE_UNCONFIGURED','ERR_NO_REAL_PROFILE','ERR_TARGET_PROFILE_INVALID'],
  'routing scope, allow list and dedicated path': ['ERR_ALLOW_LIST_EMPTY','ERR_SCOPE_CONFIRMATION_REQUIRED','ERR_FAILOVER_SCOPE_UNCONFIRMED','ERR_FAILOVER_DEDICATED_CONFLICT','ERR_FAILOVER_CLASH_GROUP_ACTIVE','ERR_FAILOVER_CONTEXT_UNVERIFIED'],
  'local tunnel, core and retry rate': ['ERR_MTU_MISMATCH','ERR_TUN_REBUILD_TIMEOUT','ERR_TUN_REBUILD_FAILED','ERR_IPV6_UNSUPPORTED','ERR_IPV6_MISMATCH','ERR_RECOVERY_RATE_LIMITED','CORE_LIBRARY_UNAVAILABLE','ERR_CORE_NOT_LINKED']
};

async function replay(terminal, uiExtras = {}) {
  const h=create(), now=Date.now();
  const current={generation:h.gen,requestId:'sim',updatedAtMs:now};
  const ui={...M.createDefaultUiControlState(), ...current, phase:'TUN_PROBE_ACTIVE', connectionStateMirror:'CONNECTED',
    desiredAction:M.DesiredVpnAction.START, authorizationGranted:true,...uiExtras};
  const ext={...M.createDefaultExtensionSnapshot(),...terminal,...current};
  const vpn=M.VpnStateReconciler.reconcile(ui,ext,M.SystemVpnActiveCheck.UNAVAILABLE,now);
  h.ctrl.reconcileIntoStateMachine(vpn,ext);
  const snap=h.sm.getSnapshot();
  h.deliver({epoch:h.gen,code:M.VPN_EVENT_CODE_ERROR});
  h.wake();await h.settle();
  return {state:snap.state,code:snap.errorCode,attempts:h.attempts.length,starts:h.starts.length};
}
for(const [label,codes] of Object.entries(blocks)){
  test('matrix no failover for '+label,async t=>{
    const raw=generatedTerminal(t,'FAKE_TUNNEL_FAILURE'),wrong=[];
    for(const coreErrorCode of codes){
      for(const exhaustedBefore of [true,false]){
        const recoverySummary=exhaustedBefore ? raw.recoverySummary : {...raw.recoverySummary,l1Calls:0,l2Calls:0,l3Calls:0};
        const res=await replay({...raw,coreErrorCode,recoverySummary,lastErrorMessage:'synthetic'});
        if(!['FAILED','ACTION_REQUIRED'].includes(res.state) || res.code==='ERR_RECOVERY_TERMINAL_L4'||res.starts||res.attempts){
          wrong.push({coreErrorCode,exhaustedBefore,...res});
        }
      }
    }
    t.diagnostic(codes.length*2+' snapshots');assert.deepEqual(wrong,[]);
  });
}
test('matrix system rejection takes precedence over a simultaneous terminal signal',async t=>{
  const raw=generatedTerminal(t,'FAKE_TUNNEL_FAILURE');
  const res=await replay(raw,{phase:'AUTH_DENIED',authorizationGranted:false,lastErrorCode:2203001,lastErrorMessage:'simulated rejected'});
  assert.equal(res.code,'AUTH_DENIED');assert.equal(res.state,'ACTION_REQUIRED');assert.equal(res.starts,0);
});
for(const code of ['FAKE_CONNECTION','FAKE_TUNNEL_FAILURE','FAKE_DNS_ERROR']){
  test('matrix actual same-node exhaustion can switch on '+code,async t=>{
    const raw=generatedTerminal(t,code),res=await replay(raw);
    t.diagnostic(JSON.stringify({source:raw.coreErrorCode,...res}));
    assert.equal(res.code,'ERR_RECOVERY_TERMINAL_L4');assert.equal(res.starts,1);assert.equal(res.attempts,1);
  });
}
