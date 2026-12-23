import assert from 'node:assert/strict';
import { after, test } from 'node:test';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { tmpdir } from 'node:os';
import { pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const read = file => readFileSync(new URL('../../app/entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8');
// Exercise the real node eligibility check, preset catalog and atomic scope writes.
const temp = mkdtempSync(join(tmpdir(), 'lf-simple-ui-'));
after(() => rmSync(temp, { recursive: true, force: true }));
const seen = new Set();
function compile(file) {
  const target = join(temp, file + '.mjs');
  if (!seen.has(file)) {
    seen.add(file);
    const js = stripTypeScriptTypes(read(file), { mode:'transform' })
      .replace(/from\s+(['"])(\.[^'"]+)\1/g, (_, q, rel) => {
        compile(join(dirname(file), rel));
        return 'from ' + q + rel + '.mjs' + q;
      });
    mkdirSync(dirname(target), { recursive:true });
    writeFileSync(target, js);
  }
  return pathToFileURL(target).href;
}
const { SplitTunnelStore } = await import(compile('core/SplitTunnelStore'));
const { ProfileConfigManager } = await import(compile('core/ProfileConfigManager'));
const { InMemoryStorageBackend } = await import(compile('core/FileStorageBackend'));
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
function fixture(connected = false) {
  const methods = excerpt(index, '  private openSplitReview(', '  private async handleReconnectApplySplitChanges(');
  const uiMethods = excerpt(ui, '  private smartSwitchOn()', '  @Builder\n  private buildSimpleRouting()');
  const Main = new Function('ConnectionState', 'SplitTunnelStore', 'ProfileConfigManager',
    stripTypeScriptTypes('class Main {' + methods + uiMethods + '}') + '\nreturn Main;')(state, SplitTunnelStore, ProfileConfigManager);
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

const trojan = {...ProfileConfigManager.createEmptyTemplateProfile(), server:'192.0.2.1',
  serverName:'proxy.example.invalid', credential:'fixture'};
const vision = {...trojan, protocol:'vless', credential:'06d18c2f-9cb5-4f58-a3f9-45999aa544e1',
  reality:{flow:'xtls-rprx-vision', fingerprint:'chrome', shortId:'ab12',
    publicKey:Buffer.alloc(32,3).toString('base64url')}};
function coreChoice(connected,mini,profile) {
  const f=fixture(connected);
  const db=new InMemoryStorageBackend();
  const store=new SplitTunnelStore(db);
  const self='com.example.linkflow';
  assert.ok(store.setRoutingPolicy('global_proxy',self).ok);
  store.setScopeExpansionConfirmed(true,self);
  const resolve=()=>store.resolveEffectiveSplitConfig(self);
  const reload=()=>new SplitTunnelStore(db).resolveEffectiveSplitConfig(self);
  const initial=resolve();
  assert.ok(initial.valid);
  assert.deepEqual(initial.trustedApplications,[three[2]]);
  const sync=()=>{
    const draft=resolve();
    Object.assign(f.x,{splitResolution:draft, resolution:draft, splitMode:draft.mode, routingPolicy:draft.routingPolicy});
    Object.assign(f.receipt,{appliedSplitMode:draft.mode,appliedRoutingPolicy:draft.routingPolicy,
      appliedScopeFingerprint:draft.candidateScopeFingerprint});
  };
  Object.assign(f.x,{settingsSnap:{useMiniBox:mini},profileStore:{
    resolveSelectedProfileForConnect:()=>({ok:profile!==null,profile,errorMessage:''})
  },probeService:{getSelfBundleName:()=>self},splitStore:store,refreshSplitView:sync});
  sync();
  return {...f,initial,reload,db};
}
test('mini-box blocks incompatible smart scope before saving even when disconnected',()=>{
  for(const connected of [true,false]){
    for(const unsupported of [null,{...trojan,transport:{type:'grpc'}},{...trojan,serverName:''},
        {...trojan,server:'2001:db8::1'},{...vision,transport:{type:'ws',path:'/',host:'',serviceName:''}}]){
      const {x,events,dialog,initial,reload,db}=coreChoice(connected,true,unsupported);
      const writes=db.writeCount;
      x.requestSimpleSmart(true);
      dialog()?.secondaryButton?.action();
      assert.deepEqual(events,[]);
      assert.equal(db.writeCount,writes);
      assert.deepEqual(reload(),initial);
      assert.match(dialog().message,/sing-box/);
      assert.equal(x.settingsSnap.useMiniBox,true);
      assert.equal(x.splitShowAdvancedPage,false);
    }
  }
});
test('mini-box smart routing saves exactly three apps on confirmation and restores the browser on disable',()=>{
  for(const connected of [true,false]){
    for(const node of [trojan,vision]){
      const {x,events,dialog,initial,reload,db}=coreChoice(connected,true,node);
      const writes=db.writeCount;
      x.requestSimpleSmart(true);
      assert.deepEqual(events,[]);
      assert.deepEqual(reload(),initial);
      assert.equal(dialog().message,'only three');
      dialog().secondaryButton.action();
      assert.deepEqual(events,connected?['reconnect']:[]);
      assert.equal(db.writeCount,writes+1);
      const saved=reload();
      assert.equal(saved.mode,'ALLOW_LIST');
      assert.equal(saved.routingPolicy,'overseas_proxy');
      assert.deepEqual(saved.trustedApplications.slice().sort(),three.slice().sort());
      assert.deepEqual(saved.blockedApplications,[]);
      assert.ok(saved.valid && saved.scopeExpansionConfirmed && !saved.requiresScopeConfirmation);
      assert.equal(saved.confirmedScopeFingerprint,saved.candidateScopeFingerprint);
      x.profileStore=null; // An unavailable node must not trap the user in a wider scope.
      x.requestSimpleSmart(false);
      dialog().secondaryButton.action();
      assert.deepEqual(reload().trustedApplications,initial.trustedApplications);
      assert.equal(reload().routingPolicy,initial.routingPolicy);
      assert.equal(db.writeCount,writes+2);
    }
  }
});
test('smart scope confirmation rechecks the core, selected node and availability of the profile store',()=>{
  for(const connected of [true,false]){
    for(const change of ['core','node','store']){
      const {x,events,dialog,initial,reload,db}=coreChoice(connected,change!=='core',
        change==='core'?{...trojan,transport:{type:'grpc'}}:trojan);
      const writes=db.writeCount;
      x.requestSimpleSmart(true);
      const confirm=dialog().secondaryButton.action;
      if(change==='core') x.settingsSnap.useMiniBox=true;
      if(change==='node') x.profileStore.resolveSelectedProfileForConnect=()=>({ok:true,profile:{...vision,tlsInsecure:true}});
      if(change==='store') x.profileStore=null;
      confirm();
      assert.deepEqual(events,[],change);
      assert.equal(db.writeCount,writes);
      assert.deepEqual(reload(),initial);
      assert.match(dialog().message,/sing-box/);
    }
  }
  const {x,events,draft,dialog}=fixture(false);
  x.settingsSnap={useMiniBox:true};
  Object.assign(draft,{mode:'ALLOW_LIST',trustedApplications:three});
  x.requestSimpleSmart(false);
  dialog().secondaryButton.action();
  assert.deepEqual(events,['disable']);
});

function livePicker() {
  const pick=excerpt(index,'  private buildEntryStatusMap(', '  private openSplitReview(');
  const card=excerpt(ui,'  private isContainerHostApplied(', '  private displayedPresetPickerItems(');
  const Main=new Function('ConnectionState','SplitTunnelMode','SplitPlainLanguagePresenter',
    stripTypeScriptTypes('class Main {'+pick+card+'}')+'\nreturn Main;')(state,modes,{buildPresetAppCardStatus:v=>v});
  const receipt={active:true,generation:3,requestId:'id',appliedSplitMode:'BYPASS_LIST',appliedSplitCount:1,
    appliedRoutingPolicy:'global_proxy',appliedScopeFingerprint:'live',appliedTrustedApplications:[]};
  const saved={valid:true,mode:'BYPASS_LIST',trustedApplications:[],blockedApplications:[three[0]],routingPolicy:'global_proxy',
    candidateScopeFingerprint:'live',requiresScopeConfirmation:false};
  const checks=[];
  const x=Object.assign(new Main(),{
    controller:{getActiveScopeReceipt:()=>receipt},probeService:{getSelfBundleName:()=>'self'},
    connState:'CONNECTED',connectionState:'CONNECTED',isVerifyingConnection:false,isReattachTimedOut:false,
    splitProbedPresenceItems:[],currentPresetPickerQuery:'host',appliedSplitResolution:saved,splitMode:saved.mode,
    splitResolution:{...saved,candidateScopeFingerprint:'draft',blockedApplications:[three[1]]},
    scopeSyncStatus:{hasReceipt:true,hasPendingChanges:true,activeFingerprint:'live',activeReceipt:receipt},
    pendingChangePreview:{hasPendingChanges:true},resolution:{requiresScopeConfirmation:false},
    isContainerHostSelected:()=>true,getProbedEntryStatus:()=>'no_probe',
    splitStore:{getSelectablePresetApps:(q,m,trusted,conn,verified,pending,confirm,v,t,mode,blocked)=>{
      checks.push({q,verified,blocked,mode,pending});return [];
    },getMode:()=>modes.BYPASS_LIST,isContainerHostChecked:()=>false,hasPreManualPresetSnapshot:()=>false,
    buildManualPresetConfirmationPreview:()=>null}
  });
  const show=id=>x.containerHostCardStatus({verifiedBundleName:three[id]});
  return {x,checks,receipt,show};
}
test('cold attach cannot turn missing, stale or incomplete exclusions into all-app membership',()=>{
  for (const change of ['missing','old','partial','moved','policy','no_receipt']) {
    const {x,receipt,checks,show}=livePicker();
    if(change==='missing')x.appliedSplitResolution=null;
    if(change==='old')x.appliedSplitResolution.candidateScopeFingerprint='old';
    if(change==='partial')receipt.appliedSplitCount=2;
    if(change==='moved')receipt.appliedScopeFingerprint='new';
    if(change==='policy')receipt.appliedRoutingPolicy='designated_only';
    if(change==='no_receipt')receipt.active=false;
    x.refreshManualPresetPickerState();
    assert.equal(checks.length,2);
    assert.ok(checks.every(c=>!c.verified && c.pending),change);
    for(const n of [0,1]){
      assert.equal(show(n).hasVerifiedReceipt,false,change);
      assert.equal(show(n).appliedInActiveSession,false,change);
    }
    assert.equal(x.scopeSyncStatus.hasReceipt,true);
  }
});
test('verified exclusion list takes precedence over pending edits and cold attach can use a matching draft',()=>{
  for(const cold of [true,false]){
    const {x,checks,show}=livePicker();
    if(cold){x.splitResolution=x.appliedSplitResolution;x.appliedSplitResolution=null}
    x.refreshManualPresetPickerState();
    assert.ok(checks.every(c=>c.verified&&c.blocked[0]===three[0]));
    assert.equal(show(0).appliedInActiveSession,false);
    assert.equal(show(1).appliedInActiveSession,true);
  }
});
test('presets only reflect complete live allow-list or all-app receipts',()=>{
  for(const mode of ['ALLOW_LIST','ALL_APPS']){
    const {x,receipt,show}=livePicker();
    x.appliedSplitResolution=null;
    Object.assign(receipt,{appliedSplitMode:mode,appliedSplitCount:mode==='ALLOW_LIST'?1:0,
      appliedTrustedApplications:mode==='ALLOW_LIST'?[three[1]]:[]});
    x.refreshManualPresetPickerState();
    assert.equal(show(0).appliedInActiveSession,mode==='ALL_APPS');
    assert.equal(show(1).appliedInActiveSession,true);
    receipt.appliedSplitCount++;
    x.refreshManualPresetPickerState();
    assert.equal(show(1).hasVerifiedReceipt,false);
    assert.equal(show(1).appliedInActiveSession,false);
  }
});
test('visible routing tab does not rebuild the picker for unchanged samples',()=>{
  const tick=excerpt(index,'    const presetSyncKey:',"    if (this.subPage === 'traffic_stats')");
  const run=new Function(stripTypeScriptTypes(tick));
  const {x,receipt}=livePicker();let n=0;
  Object.assign(x,{activeTab:2,refreshManualPresetPickerState:()=>n++,lastPresetSyncKey:''});
  for(let i=0;i<1000;i++)run.call(x);
  assert.equal(n,1);
  receipt.appliedSplitCount++;
  run.call(x);
  x.appliedSplitResolution=null;
  run.call(x);
  Object.assign(receipt,{appliedSplitMode:'ALLOW_LIST',appliedTrustedApplications:[three[2]]});
  run.call(x);
  receipt.appliedTrustedApplications=[three[1]];
  run.call(x);
  x.isVerifyingConnection=true;
  run.call(x);
  assert.equal(n,6);
});
