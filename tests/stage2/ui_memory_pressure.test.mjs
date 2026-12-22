// Run the actual UI methods with a fake ability, clock and stores. No device or timer.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const read = name => readFileSync(new URL('../../app/entry/src/main/ets/' + name + '.ets', import.meta.url), 'utf8');
const fail = () => assert.fail('unexpected timer or connection work');
function methods(source, names, globals = {}) {
  const lines = source.split('\n');
  const body = names.map(name => {
    const from = lines.findIndex(line => new RegExp('^  (?:(?:private|public) )?' + name + '[(]').test(line));
    const to = lines.indexOf('  }', from);
    assert.ok(from >= 0 && to > from, name);
    return lines.slice(from, to + 1).join('\n');
  });
  return runInNewContext(stripTypeScriptTypes('class Fixture {\n'+body.join('\n')+'\n}')+'\nFixture',
    {setTimeout:fail, setInterval:fail, ...globals});
}
const index = read('pages/Index');
const Page = methods(index, ['trimUiCaches', 'refreshSplitView', 'dispatchFeedbackActionKind',
  'buildCurrentRulePackContext'], {
  SplitPlainLanguagePresenter: {buildProxiedInstalledApps: (_a,_b,linked) => linked}
});
const keys = ['splitPriorityApps', 'splitQuickShortcuts', 'splitMoreCommonApps',
  'splitCatalogSearchResults', 'splitFavoriteApps', 'splitProxiedInstalledApps'];
function page() {
  const target = Object.assign(new Page(), {
    activeTab:0, subPage:'none', logEvents:['record'], currentCatalogQuery:'demo',
    pendingRefreshPayload:{text:'draft'}, pendingRulePackPreview:{version:2}, showImportModal:true,
    appliedSplitSnapshot:{rev:1}, activeRulePackContext:{packVersion:'pinned'},
    cachedRulePackContext:{packVersion:'preview'}, cachedRulePackContextKey:'preview',
    rulePackContext:{packVersion:'preview'}, controller:{stopSession:fail, startSession:fail}
  });
  for (const key of keys) target[key] = ['old'];
  return target;
}

test('background and API 26 level events coalesce, with one urgent escalation and no timer', () => {
  const pageState = page();
  const storage = new Map();
  const updates = [];
  let now = 100;
  const MemoryLevel = {
    MEMORY_LEVEL_MODERATE:0, MEMORY_LEVEL_LOW:1, MEMORY_LEVEL_CRITICAL:2,
    MEMORY_LEVEL_UI_HIDDEN:3, MEMORY_LEVEL_BACKGROUND_MODERATE:4,
    MEMORY_LEVEL_BACKGROUND_LOW:5, MEMORY_LEVEL_BACKGROUND_CRITICAL:6
  };
  const Ability = methods(read('entryability/EntryAbility'), ['onBackground','onMemoryLevel','requestUiCacheTrim'], {
    AbilityConstant:{MemoryLevel}, Date:{now:()=>now}, hilog:{info(){}}, LOG_DOMAIN:0, LOG_TAG:'',
    AppStorage:{
      get:key=>storage.get(key),
      setOrCreate(key,value) {
        storage.set(key,value);
        if (key === 'linkflowUiTrimRevision') {
          updates.push(value);
          pageState.trimUiCaches();
        }
      }
    }
  });
  assert.match(index, /@StorageProp\('linkflowUiTrimRevision'\) @Watch\('trimUiCaches'\)/);
  const ability = Object.assign(new Ability(),{lastUiTrimAtMs:-1,lastUiTrimUrgent:false});
  ability.onMemoryLevel(0);
  ability.onMemoryLevel(77);
  assert.deepEqual(updates,[]);
  ability.onBackground();
  assert.equal(storage.get('isUiForeground'),false);
  ability.onMemoryLevel(3);
  ability.onMemoryLevel(4);
  assert.deepEqual(updates,[1]);
  now += 10;
  for(let i=0; i<40; i++) ability.onMemoryLevel([1,2,5,6][i%4]);
  assert.deepEqual(updates,[1,2]);
  now+=30000;
  ability.onMemoryLevel(6);
  assert.deepEqual(updates,[1,2,3]);
  now=10; // Clock rollback must not block later pressure signals.
  ability.onMemoryLevel(1);
  assert.deepEqual(updates,[1,2,3,4]);
});

test('only off-tab render lists are released, while visible views and current edits survive', () => {
  const p = page();
  const preserved = ['pendingRefreshPayload','pendingRulePackPreview','appliedSplitSnapshot',
    'activeRulePackContext','currentCatalogQuery','showImportModal'];
  const before = preserved.map(k=>p[k]);
  p.trimUiCaches();
  assert.equal(p.logEvents.length,0);
  for (const k of keys) assert.equal(p[k].length,0,k);
  assert.equal(p.cachedRulePackContext,null);
  assert.equal(p.rulePackContext,null);
  preserved.forEach((k,i)=>assert.equal(p[k],before[i],k));
  const live = page();
  live.activeTab = 2;
  live.trimUiCaches();
  for (const k of keys) assert.deepEqual(live[k],['old'],k);
  assert.equal(live.rulePackContext.packVersion,'preview');
  live.subPage='diagnostics_log';
  live.logEvents=['shown'];
  live.trimUiCaches();
  assert.deepEqual(live.logEvents,['shown']);
});

test('off-tab refresh skips view-only work, returning from home reloads the same search', () => {
  const p = page();
  let catalogRuns = 0;
  const store = new Proxy({
    getAppSearchEngine() {
      catalogRuns++;
      return {getAllCandidates:()=>[{stableId:'picked',linkedServiceIds:['s']}]};
    },
    searchCatalogApps:(text,kind)=>[text,kind]
  }, {get:(obj,key)=>obj[key]??(()=>['loaded'])});
  Object.assign(p,{controller:null, splitStore:store, probeService:{getSelfBundleName:()=>''},
    rulePackManager:null, refreshPlainSplitPresentations(){}, refreshManualPresetPickerState(){},
    clearHomeFeedback(){}});
  p.trimUiCaches();
  p.refreshSplitView();
  assert.equal(catalogRuns,0);
  p.dispatchFeedbackActionKind('open_split');
  assert.equal(p.activeTab,2);
  assert.equal(catalogRuns,1);
  for (const k of keys) assert.ok(p[k].length>0,k);
  assert.deepEqual(p.splitCatalogSearchResults,['demo','all']);
  assert.equal(p.splitProxiedInstalledApps[0],'picked');
});

test('UI previews reuse read-only pack arrays and a swap does not change the pinned generation', () => {
  const Manager = methods(read('core/RulePackManager'), ['applySnapshotInMemory','getCnFullDomains',
    'getCnDomainSuffixes','getCnIpCidrs','getActiveVersionLabel']);
  const manager = new Manager();
  manager.getStatus = () => ({activeVersion:manager.getActiveVersionLabel(), source:manager.source,
    verifiedSha256:manager.verifiedSha256});
  const snapshot = v => ({manifest:{packVersion:v},services:{},
    cnFull:Object.freeze([v]),cnSuffixes:Object.freeze([v]),cnCidrs:Object.freeze([v])});
  const p=page(), first=snapshot('first'), next=snapshot('next');
  p.rulePackManager = manager;
  manager.applySnapshotInMemory(first,1,0,2,'active_sandbox','');
  p.activeRulePackContext=p.buildCurrentRulePackContext();
  assert.equal(p.activeRulePackContext.cnFullDomains,first.cnFull);
  assert.equal(p.activeRulePackContext.cnDomainSuffixes,first.cnSuffixes);
  assert.equal(p.activeRulePackContext.cnIpCidrs,first.cnCidrs);
  p.trimUiCaches();
  manager.applySnapshotInMemory(next,2,1,3,'active_sandbox','');
  assert.equal(p.buildCurrentRulePackContext().cnFullDomains,next.cnFull);
  assert.equal(p.activeRulePackContext.cnFullDomains,first.cnFull);
});
