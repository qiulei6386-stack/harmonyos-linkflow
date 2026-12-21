import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const read = file => readFileSync(new URL('../../app/entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8');
const ui = read('ui/SplitTunnelTabView');
const index = read('pages/Index');
const strings = read('core/LocaleManager');
const store = read('core/SplitTunnelStore');
const excerpt = (body, from, to) => {
  const start = body.indexOf(from);
  const end = body.indexOf(to, start + from.length);
  assert.ok(start >= 0 && end > start, from);
  return body.slice(start, end);
};
const state = Object.fromEntries(['DISCONNECTED', 'CONNECTING', 'CONNECTED', 'DISCONNECTING', 'RETRYING'].map(x => [x,x]));
const modes = { ALLOW_LIST: 'ALLOW_LIST', ALL_APPS: 'ALL_APPS', BYPASS_LIST: 'BYPASS_LIST' };
const three = ['com.easy.hmos.abroad','com.droi.tong','com.huawei.hmos.browser'];
const smart = (mode, policy, selected) => mode === 'ALLOW_LIST' && policy === 'overseas_proxy' &&
  three.length === selected.length && three.every(name => selected.includes(name));
function fixture(connected = false) {
  const methods = excerpt(index, '  private openSplitReview(', '  private async handleReconnectApplySplitChanges(');
  const uiMethods = excerpt(ui, '  private smartSwitchOn()', '  @Builder\n  private buildSimpleRouting()');
  const Main = new Function('ConnectionState', 'SplitTunnelStore',
    stripTypeScriptTypes('class Main {' + methods + uiMethods + '}') + '\nreturn Main;')(state, {isSimpleSmartScope:smart});
  const x = new Main();
  const draft = { valid:true, requiresScopeConfirmation:false, mode:'ALL_APPS', routingPolicy:'overseas_proxy',
    trustedApplications:[], candidateScopeFingerprint:'initial' };
  const receipt = {active:connected, appliedScopeFingerprint:'initial', appliedSplitMode:'ALL_APPS',
    appliedRoutingPolicy:'overseas_proxy', generation:1, requestId:'mock-1'};
  let recordedDialog;
  const events = [];
  Object.assign(x, {
    connState:connected?'CONNECTED':'DISCONNECTED', activeTab:2, splitShowAdvancedPage:false,
    isBusy:false, isVerifyingConnection:false, isReattachTimedOut:false, isReconnectingApply:false,
    simpleRoutingBusy:false, simpleToggleEpoch:0, pendingContainerActionPreview:null, pendingSharedNodeConflict:null,
    pendingChangePreview:{hasPendingChanges:false}, splitResolution:{...draft}, splitMode:draft.mode,
    routingPolicy:draft.routingPolicy, resolution:draft, scopeSyncStatus:{hasReceipt:connected},
    activeRouteScope:null, controller:{getActiveScopeReceipt:()=>receipt},
    probeService:{getSelfBundleName:()=>'self'}, splitStore:{
      resolveEffectiveSplitConfig:()=>draft,
      captureEditableSnapshot:()=>({simpleSmartOrigin:{scopeKey:'old'}}),
      getSimpleSmartOffTarget:()=> 'restore', getSimpleSmartOffSummary:()=> 'previous selection',
      applySimpleSmartChoice:(value)=>{events.push(value?'enable':'disable');return {ok:true,requiresConfirmation:false}}
    },
    getLocalizedBundle:()=>({locale:'zh-Hans', simpleSmartCancel:'cancel',simpleSmartEnableBody:'only three',
      simpleSmartConfirmOn:'on',simpleSmartConfirmOff:'off',simpleSmartReconnect:'reconnect',
      simpleSmartReview:'review',simpleSmartNoChange:'unchanged',simpleSmartUnverified:'unknown'}),
    getUIContext:()=>({showAlertDialog:d=>{recordedDialog=d}}),
    refreshSplitView:()=>{}, onRequestSimpleSmart:(on)=>x.requestSimpleSmart(on),
    handleReconnectApplySplitChanges:async()=>events.push('reconnect')
  });
  return { x,events,draft,receipt,dialog:()=>recordedDialog };
}

test('routing tab renders a single title, switch and icon-only advanced entry',()=>{
  const main=excerpt(ui, '  private buildSimpleRouting()', '  build() {');
  assert.equal(main.match(/\bText\(/g)?.length,1);
  assert.equal(main.match(/\bToggle\(/g)?.length,1);
  assert.equal(main.match(/\bButton\(/g)?.length,1);
  assert.match(main,/Text\(this.t\(\).splitTitle\)/);
  assert.match(main,/ic_tab_settings/);
  assert.match(main,/onToggleAdvancedPage\(true\)/);
  assert.doesNotMatch(main,/buildPlainScope|ContainerHostCard|buildLocalRoute|feedbackMessage|onEnableAllAppsSmartMode|TextInput\(/);
  assert.match(ui,/if \(this.showAdvancedPage\) \{\s*this.buildAdvancedSubpage\(\)\s*\} else \{\s*this.buildSimpleRouting\(\)/);
  assert.equal(ui.match(/this.buildAdvancedHeader\(\)/g)?.length,2);
  assert.match(ui,/this.buildWebsiteSettings\(\)/);
  assert.match(ui,/this.onToggleAdvancedPage\(false\)/);
  for(const name of ['buildSharedNodePicker','buildPendingContainerActionPreviewCard','buildLocalRoutePredictorCard','buildConnectedPendingChangesCard']) {
    assert.ok(ui.includes('this.'+name+'('));
  }
  assert.ok(store.includes('static isSimpleSmartScope('));
  for(const lang of ['仅出境易、卓易通和华为浏览器','僅出境易、卓易通和華為瀏覽器','EasyAbroad, DroiTong and Huawei Browser']) assert.ok(strings.includes(lang));
});

test('neither the legacy all-apps setting nor selecting one host implies the three-app smart preset',()=>{
  const {x,draft}=fixture();
  assert.equal(x.smartSwitchOn(),false);
  x.splitMode=modes.ALLOW_LIST;
  draft.trustedApplications=three.slice(0,1);
  assert.equal(x.smartSwitchOn(),false);
  draft.trustedApplications=three.slice().reverse();
  assert.equal(x.smartSwitchOn(),true);
  x.routingPolicy='global_proxy';
  assert.equal(x.smartSwitchOn(),false);
  x.routingPolicy='overseas_proxy'; draft.requiresScopeConfirmation=true;
  assert.equal(x.smartSwitchOn(),false);
});

test('dismissing the switch confirmation never changes routing or starts the VPN',()=>{
  const {x,events,dialog}=fixture();
  const k=x.smartSwitchKeys()[0];
  x.requestSmartToggle(true);
  assert.notEqual(k,x.smartSwitchKeys()[0]);
  assert.equal(dialog().message,'only three');
  dialog().primaryButton.action();
  assert.deepEqual(events,[]);
  assert.equal(x.smartSwitchOn(),false);
  x.requestSmartToggle(true);
  dialog().secondaryButton.action();
  assert.deepEqual(events,['enable']);
});

test('reconnect needs an explicit click and a matching live session at confirmation time',()=>{
  for(const changed of ['same','generation','scope','tab','pending','offline']){
    const {x,draft,receipt,events,dialog}=fixture(true);
    x.requestSimpleSmart(true);
    assert.equal(dialog().secondaryButton.value,'reconnect');
    assert.deepEqual(events,[]);
    if(changed==='generation')receipt.generation++;
    if(changed==='scope')draft.candidateScopeFingerprint='other';
    if(changed==='tab')x.activeTab=1;
    if(changed==='pending')x.pendingChangePreview.hasPendingChanges=true;
    if(changed==='offline')x.connState='DISCONNECTED';
    dialog().secondaryButton.action();
    assert.deepEqual(events,changed==='same'?['enable','reconnect']:[],changed);
  }
});

test('pending or unverified changes are reviewed without broadening scope; storage failure cannot reconnect',()=>{
  for(const reason of ['pending','scope','verification','conflict','disk']){
    const {x,events,draft,dialog}=fixture(true);
    if(reason==='pending')x.pendingChangePreview.hasPendingChanges=true;
    if(reason==='scope')draft.requiresScopeConfirmation=true;
    if(reason==='verification')x.isReattachTimedOut=true;
    if(reason==='conflict')x.pendingContainerActionPreview={};
    if(reason==='disk')x.splitStore.applySimpleSmartChoice=()=>({ok:false,errorMessage:'disk error'});
    x.requestSimpleSmart(true);
    if(reason==='disk')dialog().secondaryButton.action();
    else assert.equal(dialog(),undefined);
    assert.deepEqual(events,[]);
    assert.equal(x.splitShowAdvancedPage,true);
    assert.equal(x.splitFeedbackError,true);
  }
});

test('a changed restore target invalidates a pending confirmation even when the summary is identical',()=>{
  for (const changed of [true,false]) {
    const {x,events,draft,dialog}=fixture();
    Object.assign(draft, {mode:'ALLOW_LIST',trustedApplications:three});
    x.splitMode=draft.mode;
    x.requestSmartToggle(false);
    assert.equal(dialog().message,'previous selection');
    if (changed) x.splitStore.captureEditableSnapshot=()=>({simpleSmartOrigin:{scopeKey:'new'}});
    dialog().secondaryButton.action();
    assert.deepEqual(events,changed?[]:['disable']);
  }
});

test('a running session with unapplied edits shows the verified scope, not the saved draft',()=>{
  const {x,draft}=fixture(true);
  x.splitMode='ALLOW_LIST';
  draft.trustedApplications=three;
  x.scopeSyncStatus={isSessionActive:true,hasReceipt:true,hasPendingChanges:true,activeFingerprint:'old'};
  x.activeRouteScope={mode:'ALL_APPS',routingPolicy:'overseas_proxy',trustedApplications:[]};
  assert.equal(x.smartSwitchOn(),false);
  x.activeRouteScope={mode:'ALLOW_LIST',routingPolicy:'overseas_proxy',trustedApplications:three};
  x.splitMode='ALL_APPS';
  draft.trustedApplications=[];
  assert.equal(x.smartSwitchOn(),true);
  x.scopeSyncStatus.hasReceipt=false;
  assert.equal(x.smartSwitchOn(),false);
});

test('cold reattach shows the received application scope without relying on the node predictor',()=>{
  const {x,draft}=fixture(true);
  x.connectionState=state.CONNECTED;
  const live={active:true,appliedSplitMode:modes.ALLOW_LIST, appliedRoutingPolicy:'overseas_proxy',
    appliedTrustedApplications:three.slice().reverse(),appliedSplitCount:3,appliedScopeFingerprint:'running'};
  x.scopeSyncStatus={isSessionActive:true,hasReceipt:true,hasPendingChanges:true,activeFingerprint:'running',activeReceipt:live};
  x.activeRouteScope=null;
  assert.equal(x.smartSwitchOn(),true);
  x.activeRouteScope={mode:modes.ALLOW_LIST,routingPolicy:'overseas_proxy',trustedApplications:three};
  for(const change of [{appliedSplitCount:1},{appliedTrustedApplications:three.slice(0,1)},
    {appliedRoutingPolicy:'global_proxy'}, {appliedSplitMode:modes.ALL_APPS}, {active:false}]) {
    x.scopeSyncStatus.activeReceipt={...live,...change};
    assert.equal(x.smartSwitchOn(),false,JSON.stringify(change));
  }
  x.splitMode=modes.ALLOW_LIST;
  draft.trustedApplications=three;
  x.scopeSyncStatus={isSessionActive:false,hasReceipt:false,hasPendingChanges:false};
  assert.equal(x.smartSwitchOn(),false,'a connected session with no receipt cannot use the draft');
  x.connectionState=state.DISCONNECTED;
  assert.equal(x.smartSwitchOn(),true,'when disconnected the saved choice remains visible');
  x.isVerifyingConnection=true;
  assert.equal(x.smartSwitchOn(),false);
});
