// Run from the repository root with Node 24:
// node --test tests/stage2/split_scope_and_dedicated_regression.test.mjs
// Offline only. Uses the repository's ETS, bundled rules, synthetic profiles and memory storage.
// Checks compiled routing and DNS configuration, without claiming any on-device traffic results.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { registerHooks, stripTypeScriptTypes } from 'node:module';
import { createHash } from 'node:crypto';

const main = new URL('../../app/entry/src/main/', import.meta.url);
const ets = new URL('ets/', main).href;
const hooks = registerHooks({
  resolve(specifier, context, next) {
    if (context.parentURL?.startsWith(ets) && specifier.startsWith('.')) {
      const url = new URL(specifier, context.parentURL);
      if (!url.pathname.endsWith('.ets')) url.pathname += '.ets';
      return { url: url.href, shortCircuit: true };
    }
    return next(specifier, context);
  },
  load(url, context, next) {
    if (!url.startsWith(ets) || !url.endsWith('.ets')) return next(url, context);
    const source = stripTypeScriptTypes(readFileSync(new URL(url), 'utf8'), { mode: 'transform' });
    return { source, format: 'module', shortCircuit: true };
  }
});
const { SplitTunnelStore } = await import(ets + 'core/SplitTunnelStore.ets');
const { SplitPlainLanguagePresenter } = await import(ets + 'core/SplitPlainLanguagePresenter.ets');
const { ProfileConfigManager } = await import(ets + 'core/ProfileConfigManager.ets');
const { LocalRoutePredictor } = await import(ets + 'core/LocalRoutePredictor.ets');
const { SmartRoutingRules } = await import(ets + 'core/SmartRoutingRules.ets');
const { RulePackManager } = await import(ets + 'core/RulePackManager.ets');
const { InMemoryStorageBackend } = await import(ets + 'core/FileStorageBackend.ets');
const { SplitTunnelMode } = await import(ets + 'common/ProbeModels.ets');
const {ActiveScopeReceiptTracker}=await import(ets+"core/ActiveScopeReceiptTracker.ets");
const {ConnectionState,ExtensionLifecycleState,Stage1ProbePhase}=await import(ets+"common/ProbeModels.ets");
hooks.deregister();

const self = 'com.linkflow.test.offline';
const browser = 'com.huawei.hmos.browser';
const raw = name => readFileSync(new URL('resources/rawfile/rules/' + name + '.json', main), 'utf8');
const bundle = {
  manifestJson: raw('manifest'), serviceGroupsJson: raw('service_groups'),
  cnDomainsJson: raw('cn_domains'), cnIpJson: raw('cn_ip')
};
const pack = new RulePackManager(new InMemoryStorageBackend(), {
  sha256Hex: text => createHash('sha256').update(text, 'utf8').digest('hex')
}, '/memory/rules', bundle);
assert.equal(pack.getStatus().ready, true, 'Bundled rule pack must be usable');
const cnRules = JSON.parse(bundle.cnDomainsJson).rules;

function fixture() {
  const memory = new InMemoryStorageBackend();
  // Each call simulates a fresh app process opening the same persisted settings.
  return () => new SplitTunnelStore(memory, pack.getServiceGroups());
}

function applied(result) {
  assert.equal(result.ok, true, result.errorMessage);
}
function resolution(store) {
  const res = store.resolveEffectiveSplitConfig(self);
  assert.equal(res.valid, true, res.errorMessage);
  return res;
}
function confirmIfNeeded(store) {
  if (store.resolveEffectiveSplitConfig(self).requiresScopeConfirmation) {
    store.setScopeExpansionConfirmed(true, self);
  }
  return resolution(store);
}
function profile(profileId) {
  const server = profileId + '.example.invalid';
  return {
    profileId, label: profileId, server, serverName: server, serverPort: 443,
    protocol: 'trojan', credential: 'offline-test-only', tlsEnabled: true,
    cipherMethod: '', alterId: 0
  };
}
function compiled(res) {
  const bindings = res.serviceNodeBindings ?? [];
  const extra = bindings.map(b => ({ ...b, profile: profile(b.profileId) }));
  const built = ProfileConfigManager.buildSingBoxConfig(
    profile('primary'), ProfileConfigManager.createDefaultDnsPolicy(),
    { ...ProfileConfigManager.createDefaultTunRuntimeConfig(),
      splitMode: res.mode, splitBundleNames: res.trustedApplications, acceptIpv6: false },
    { ...res, enableIpv6Rules: false, serviceOutboundAssignments: bindings },
    pack.getServiceGroups(), pack.getActiveCnDomainsPath(), pack.getActiveCnIpPath(), extra
  );
  assert.equal(built.valid, true, built.validation.errors.join(', '));
  return JSON.parse(built.configJson);
}

// Inspect the FIRST matching domain rule in the actual JSON. No reliance on the
// app's own preview. Inputs here assume a public address outside CN when unknown.
function target(config, host) {
  function matches(item) {
    return item.domain?.includes(host) ||
      item.domain_suffix?.some(s => host === s || host.endsWith('.' + s));
  }
  function hits(rule) {
    if (matches(rule)) return true;
    return rule.rule_set?.some(tag => {
      const set = config.route.rule_set.find(s => s.tag === tag);
      if (set.type === 'inline') return set.rules.some(matches);
      return set.path === pack.getActiveCnDomainsPath() && cnRules.some(matches);
    });
  }
  const route = config.route.rules.find(rule => rule.outbound && hits(rule));
  const dns = (config.dns.rules ?? []).find(rule =>
    rule.server && !rule.match_response && (rule.action ?? 'route') === 'route' && hits(rule));
  return [route?.outbound ?? config.route.final, dns?.server ?? config.dns.final];
}
const direct = ['direct', 'dns-direct'];
const primary = ['proxy', 'dns-remote'];

test('全机智能分流覆盖浏览器原来的全部代理策略，国内直连、未知目标走主节点', () => {
  const open = fixture();
  const store = open();
  applied(store.setManualSelectedRoutingPolicy('global_proxy', self));
  const original = confirmIfNeeded(store);
  assert.ok(SplitPlainLanguagePresenter.isBrowserOnlyScope(original));
  assert.deepEqual(target(compiled(original), 'www.baidu.com'), primary);
  applied(store.enableAllAppsSmartMode(self));
  assert.ok(store.resolveEffectiveSplitConfig(self).requiresScopeConfirmation);
  store.setScopeExpansionConfirmed(true, self);
  const res = resolution(open());
  const config = compiled(res);
  assert.equal(res.mode, SplitTunnelMode.ALL_APPS);
  assert.deepEqual([res.routingPolicy, ...target(config, 'www.baidu.com')],
    ['overseas_proxy', ...direct], '全机智能分流必须恢复国内域名直连和本地 DNS');
  assert.ok(config.route.rules.some(r => r.rule_set?.includes('lf-cn-ip') && r.outbound === 'direct'));
  assert.deepEqual(target(config, 'outside.example.invalid'), primary);
});

test('取消范围扩大并重启后，保留已保存的后缀直连和精确直连', () => {
  const open = fixture();
  const initial = open();
  applied(initial.addUserDomainException('example.org', 'direct', self, 'suffix'));
  applied(initial.addUserDomainException('extra.example.com', 'direct', self, 'exact'));
  confirmIfNeeded(initial);
  const store = open();
  const before = resolution(store);
  const snapshot = res => {
    const cfg = compiled(res);
    return [res.userDirectDomains, res.userDirectExactDomains,
      target(cfg, 'docs.example.org'), target(cfg, 'extra.example.com')];
  };
  assert.deepEqual(snapshot(before), [['example.org'], ['extra.example.com'], direct, direct]);
  applied(store.setAppTargetNode('cand_123_linkedin', 'dedicated', '专用节点', self));
  assert.ok(store.resolveEffectiveSplitConfig(self).requiresScopeConfirmation);
  store.cancelPendingScopeExpansion();
  const after = resolution(open());
  assert.deepEqual(snapshot(after), snapshot(before));
  assert.deepEqual(after.serviceNodeBindings, []);
  assert.deepEqual(after.enabledServiceIds, before.enabledServiceIds);
});

test('浏览器仅指定网站，改选卓易通后取消，未命中目标仍应直连', () => {
  const open = fixture();
  const initial = open();
  applied(initial.setRoutingPolicy('designated_only', self));
  confirmIfNeeded(initial);
  const store = open();
  const host = 'outside.example.invalid';
  assert.deepEqual(target(compiled(resolution(store)), host), direct);
  applied(store.selectContainerHostPreset('droitong', true, 'global_proxy', true, self));
  assert.ok(store.resolveEffectiveSplitConfig(self).requiresScopeConfirmation);
  open().cancelPendingScopeExpansion();
  const after = resolution(open());
  assert.deepEqual(after.trustedApplications, [browser]);
  assert.deepEqual([after.routingPolicy, ...target(compiled(after), host)], ['designated_only', ...direct]);
});

const linkedIn = 'cand_123_linkedin';
const host = 'www.linkedin.com';
const assignment = [linkedIn, 'dedicated', '专用节点'];

// Saved single node A is also the designated service node. The group that owns proxy
// may pick B or DIRECT. Only the group identity is known to the offline route preview.
function groupCase() {
  const open = fixture();
  const store = open();
  applied(store.setAppTargetNode(linkedIn,'node_a','Saved A',self));
  applied(store.addUserDomainException('example.org','proxy',self,'exact'));
  applied(store.addUserDomainException('example.net','direct',self,'exact'));
  confirmIfNeeded(store);
  const res = resolution(open());
  const bindings = res.serviceNodeBindings;
  const group = {
    rootGroupId:'g1', rootGroupName:'Travel', rootGroupType:'select',
    groupOutbounds:[{type:'selector',tag:'proxy',outbounds:['member_b','direct'],defaultTag:'member_b'}],
    leafOutbounds:[{profileId:'node_b',outboundTag:'member_b',profile:profile('node_b')}]
  };
  const cfg = ProfileConfigManager.buildSingBoxConfig(
    profile('node_a'),ProfileConfigManager.createDefaultDnsPolicy(),
    {...ProfileConfigManager.createDefaultTunRuntimeConfig(),splitMode:res.mode,splitBundleNames:res.trustedApplications,acceptIpv6:false},
    {...res,enableIpv6Rules:false,serviceOutboundAssignments:bindings},pack.getServiceGroups(),
    pack.getActiveCnDomainsPath(),pack.getActiveCnIpPath(),bindings.map(b=>({...b,profile:profile(b.profileId)})),group);
  assert.ok(cfg.valid,cfg.validation.errors.join(', '));
  const nodes = [{name:'Saved A',profileId:'node_a'},{name:'Member B',profileId:'node_b'}];
  const single = LocalRoutePredictor.fromEffectiveResolution(res);
  const active = LocalRoutePredictor.fromEffectiveResolution(res,'disabled_ipv4_only',group.rootGroupId,group.rootGroupName);
  const compare = (domain,live=active,draft=single,locale='zh-Hans') => LocalRoutePredictor.compareActiveAndDraft(
    domain,{label:'Browser',bundleName:browser},live,draft,nodes,'node_a',pack.getServiceGroups(),locale,
    null,'available','node_a',null,pack.getServiceGroups());
  return {active,single,compare,nodes,res,doc:JSON.parse(cfg.configJson),snapshot:store.captureEditableSnapshot()};
}

test('粘贴带跳转地址的网址只预览首个主机，专用出口和 DNS 对齐生成配置', () => {
  const {compare,doc} = groupCase();
  for (const [input,expected] of [
    ['www.linkedin.com/a?next=https://example.net',host],
    ['www.linkedin.com?next=https://example.net',host],
    ['www.linkedin.com#next=https://example.net',host],
    ['example.net/#next=https://www.linkedin.com','example.net'],
    ['https://www.linkedin.com/a?next=https://example.net',host],
    ['//www.linkedin.com:443/a',host],
    ['https://example.net@www.linkedin.com:443/a',host],
    ['https://name:placeholder@www.linkedin.com/',host],
    ['https://www.linkedin.com@foo@example.net/','example.net'],
    ['https://name@www.linkedin.com/a?from=example.net',host],
    ['https://www.linkedin.com:443/',host],
    ['https://example.net:443/#https://www.linkedin.com','example.net'],
    ['HTTPS://WWW.LinkedIn.CoM.:443/a',host],
    ['www.linkedin.com/@example.net',host]
  ]) {
    const clean=LocalRoutePredictor.normalizeTargetInput(input);
    assert.equal(clean,expected,input);
    const live=compare(clean).activeResult;
    assert.equal(live.normalizedTarget,expected);
    assert.deepEqual([live.outboundTag,live.dnsServerTag],target(doc,expected),input);
  }
});

test('IPv6 地址按数值判断回环、本地和映射地址，保持隧道覆盖限制', () => {
  const {compare,active} = groupCase();
  const dual={...active,ipv6CoverageState:'enabled_attached'};
  for (const host of ['::1','::0001','0::1','0:0:0:0:0:0:0:1','::','::ffff:127.0.0.1',
    '::ffff:c0a8:101','::ffff:192.168.1.1','fc00::1','fdff::1','febf::2']) {
    const input='https://['+host+']:443/';
    assert.equal(compare(input,dual).activeResult.priorityLayer,'lan_private',host);
    const ipv4Only = compare(input).activeResult;
    if (host.startsWith('::ffff:')) {
      assert.equal(ipv4Only.priorityLayer,'lan_private',host);
      assert.equal(ipv4Only.outboundTag,'direct',host);
    } else {
      assert.equal(ipv4Only.category,'ipv6_not_captured',host);
    }
  }
  for (const host of ['fc::1','fd::1','fe8::1','feb::1','fec0::1','::ffff:8.8.8.8','2001:db8::1']) {
    assert.equal(SmartRoutingRules.isPrivateIp(host),false,host);
  }
  for (const host of ['::1tail','2001:db8::12345','0:1:2:3:4:5:6::7','::ffff:192.168.1.999']) {
    assert.equal(SmartRoutingRules.expandIpv6ToWords(host),null,host);
  }
  assert.equal(SmartRoutingRules.matchesCidr('::ffff:192.168.1.1','::ffff:c0a8:0/112'),true);
});

test('混合地址表仅解析目标一次，跳过其他地址族，保留匹配顺序', () => {
  const cidrs=JSON.parse(bundle.cnIpJson).rules.flatMap(r=>r.ip_cidr);
  assert.ok(cidrs.length>0);
  const v4=SmartRoutingRules.parseIpv4ToUint32, v6=SmartRoutingRules.expandIpv6ToWords;
  try {
    for (const ip of ['192.0.2.222','2001:db8::9999','1.1.8.1','2400:3200::1']) {
      const ipv6=ip.includes(':');
      let reads=0,other=0;
      SmartRoutingRules.parseIpv4ToUint32=s=>{ if(s===ip) reads++; if(ipv6) other++; return v4(s); };
      SmartRoutingRules.expandIpv6ToWords=s=>{ if(s===ip) reads++; if(!ipv6) other++; return v6(s); };
      const actual=SmartRoutingRules.matchesAnyCidr(ip,cidrs);
      assert.equal(reads,1,ip);
      assert.equal(other,0,ip);
      assert.equal(actual,cidrs.some(c=>SmartRoutingRules.matchesCidr(ip,c)),ip);
    }
  } finally {
    SmartRoutingRules.parseIpv4ToUint32=v4;
    SmartRoutingRules.expandIpv6ToWords=v6;
  }
  for (const [ip,prefix,expected] of [
    ['192.0.2.33','192.0.2.32/31',true], ['192.0.2.34','192.0.2.32/31',false],
    ['2001:db8::3','2001:db8::2/127',true], ['2001:db8::4','2001:db8::2/127',false],
    ['192.0.2.1','0.0.0.0/',false], ['2001:db8::1','::/',false],
    ['192.0.2.1','0.0.0.0/0',true], ['2001:db8::1','::/0',true],
    ['192.0.2.1','::/0',false], ['2001:db8::1','0.0.0.0/0',false]
  ]) {
    assert.equal(SmartRoutingRules.matchesCidr(ip,prefix),expected);
    assert.equal(SmartRoutingRules.matchesAnyCidr(ip,[prefix]),expected);
  }
});

test('策略组占用主路由时，指定给已选单节点的网站仍显示专用出口和 DNS', () => {
  const {compare,doc,active,single,snapshot} = groupCase();
  const pair = target(doc,host);
  assert.notDeepEqual(pair,primary);
  assert.equal(doc.outbounds.find(o=>o.tag===pair[0]).server,'node_a.example.invalid');
  assert.equal(doc.dns.servers.find(s=>s.tag===pair[1]).detour,pair[0]);
  const restored = LocalRoutePredictor.fromEditableSnapshot(snapshot,self,'disabled_ipv4_only','g1','Travel');
  for (const src of [active,restored]) {
    const {activeResult:live,draftResult:draft,differsFromActive} = compare(host,src,single);
    assert.deepEqual([live.outboundTag,live.dnsServerTag],pair);
    assert.equal(live.category,'predicted_dedicated_node');
    assert.equal(live.assignedProfileId,'node_a');
    assert.equal(draft.category,'predicted_primary_vpn');
    assert.deepEqual([draft.outboundTag,draft.dnsServerTag],primary);
    assert.ok(differsFromActive);
  }
  const reversed = compare(host,single,active);
  assert.equal(reversed.activeResult.category,'predicted_primary_vpn');
  assert.equal(reversed.draftResult.category,'predicted_dedicated_node');
});

test('普通代理与待解析目标显示策略组，不把保存的节点或默认成员当成已核实出口', () => {
  const {compare,doc,active} = groupCase();
  assert.equal(doc.outbounds.find(o=>o.tag==='proxy').default,'member_b');
  for (const [locale,note] of [['zh-Hans',/未核实/],['zh-Hant',/未核實/],['en',/unverified/]]) {
    for (const domain of ['example.org','outside.example.invalid']) {
      const {activeResult:live,differsFromActive} = compare(domain,active,{...active,clashGroupId:'g2'},locale);
      assert.deepEqual([live.outboundTag,live.dnsServerTag],target(doc,domain));
      assert.equal(live.category,domain==='example.org'?'predicted_group':'depends_on_dns_resolution');
      assert.equal(live.assignedGroupId,'g1');
      assert.deepEqual([live.assignedProfileId,live.assignedProfileName],['','']);
      assert.match(live.outboundLabel,/Travel/);
      assert.match(live.caveatSummary,note);
      assert.doesNotMatch(live.outboundLabel+live.reasonSummary,/Member B|Saved A|主节点|主節點|primary node/i);
      assert.ok(differsFromActive,'different group IDs with the same name are not interchangeable');
    }
  }
  const directResult = compare('example.net');
  assert.deepEqual([directResult.activeResult.outboundTag,directResult.activeResult.dnsServerTag],direct);
  assert.equal(directResult.differsFromActive,false);
  assert.equal(compare('example.org',active,active).differsFromActive,false);
});

test('策略组信息缺失时标明未核实，避免借用另一份设置', () => {
  const {compare,active} = groupCase();
  for (const incomplete of [{...active,clashGroupId:''},{...active,clashGroupName:''}]) {
    const actual = compare(host,incomplete,active);
    assert.equal(actual.activeAvailability,'unavailable_unknown');
    assert.equal(actual.activeResult.category,'active_snapshot_unavailable');
    assert.equal(actual.activeResult.outboundTag,'');
    const draft = compare(host,active,incomplete);
    assert.equal(draft.draftResult.category,'blocked_invalid_scope');
    assert.match(draft.draftResult.outboundLabel,/未核实/);
    assert.equal(draft.draftResult.assignedProfileId,'');
  }
  assert.equal(compare(host,null,active).activeAvailability,'unavailable_unknown');
});

test('分流页分别读取当前和下次连接的策略组，更新设置后清空旧预览', () => {
  const {active,res,nodes} = groupCase();
  const view = readFileSync(new URL('ui/SplitTunnelTabView.ets',ets),'utf8');
  const fragment = (start,end) => view.slice(view.indexOf('  private '+start+'('),view.indexOf('  '+end+'('));
  const methods = fragment('computeRouteContextSemanticKey','aboutToDisappear') +
    fragment('runLocalRoutePrediction','private routeCategoryColor');
  const Page = Function('LocalRoutePredictor',stripTypeScriptTypes('class Page {\n'+methods+'\n}',{mode:'transform'})+'\nreturn Page;')(LocalRoutePredictor);
  const page = Object.assign(new Page(),{
    activeRouteScope:active, resolution:res, availableNodes:nodes, serviceGroups:pack.getServiceGroups(),
    activeServiceGroupsDoc:pack.getServiceGroups(), activePrimaryProfileId:'node_a',primaryProfileId:'node_a',
    routeCheckDomainInput:'example.org',routeCheckSelectedAppLabel:'Browser',routeCheckSelectedAppBundle:browser,
    ipv6CoverageState:'disabled_ipv4_only',locale:'zh-Hans',activeScopeAvailability:'available',
    rulePackContext:null,activeRulePackContext:null,draftClashGroupId:'g2',draftClashGroupName:'Upcoming'
  });
  page.runLocalRoutePrediction();
  assert.equal(page.routeCheckResult.activeResult.assignedGroupId,'g1');
  assert.equal(page.routeCheckResult.draftResult.assignedGroupId,'g2');
  page.draftClashGroupId = 'g3';
  page.onRouteContextChanged();
  assert.equal(page.routeCheckResult,null);
  page.runLocalRoutePrediction();
  page.activeRouteScope = {...active,clashGroupId:'g4'};
  page.onRouteContextChanged();
  assert.equal(page.routeCheckResult,null);
});

function checkDedicated(config, pair) {
  const [outbound, dns] = pair;
  assert.equal(config.outbounds.find(o => o.tag === outbound)?.server, 'dedicated.example.invalid');
  assert.equal(config.dns.servers.find(s => s.tag === dns)?.detour, outbound);
}
test('对照组：没有手动覆盖时，领英路由和 DNS 都使用专用节点', () => {
  const store = fixture()();
  applied(store.setAppTargetNode(...assignment, self));
  const config = compiled(confirmIfNeeded(store));
  checkDedicated(config, target(config, host));
  assert.deepEqual(target(config, 'unrelated.example.invalid'), primary);
});

test('排除华为浏览器时，其他浏览器的领英手动代理仍优先，规则行同时说明两项限制', () => {
  const open = fixture();
  const store = open();
  store.setMode(SplitTunnelMode.BYPASS_LIST, false, self);
  applied(store.addUserDomainException(host, 'proxy', self, 'exact'));
  applied(store.setAppTargetNode(...assignment, self));
  confirmIfNeeded(store);
  const res = resolution(open());
  assert.ok(res.blockedApplications.includes(browser));
  assert.ok(!res.blockedApplications.includes('com.quark.ohosbrowser'));
  const config = compiled(res);
  assert.deepEqual(target(config, host), primary);
  checkDedicated(config, target(config, 'linkedin.com'));
  const item = res.twoLayerAudit.items.find(a => a.stableId === linkedIn);
  assert.equal(item.effectiveStatus, 'partial_web_carriers_excluded_in_bypass');
  assert.equal(res.twoLayerAudit.conflictCount, 1);
  assert.equal(res.twoLayerAudit.effectiveCount, 0);
  assert.match(item.reasonZh, /手动.*www\.linkedin\.com.*主节点/);
  const row = SplitPlainLanguagePresenter.buildPlainCustomRuleRows(res,
    { isSessionActive: true, hasReceipt: true, hasPendingChanges: false }).find(r => r.stableId === linkedIn);
  assert.equal(row.isEffective, false);
  assert.equal(row.isPartialEffective, true);
  assert.equal(row.safePlanActionKind, 'include_browser_for_web');
  assert.match(row.detailLine, /华为浏览器排除在外/);
  assert.match(row.detailLine, /手动.*www\.linkedin\.com.*主节点/);
});

for (const [kind, pattern] of [['suffix', 'linkedin.com'], ['exact', host]]) {
  test('手动代理与领英专用节点冲突时，必须明确提示或真实使用专用出口和 DNS — ' + kind, t => {
    const open = fixture();
    const store = open();
    applied(store.addUserDomainException(pattern, 'proxy', self, kind));
    confirmIfNeeded(store);
    const preview = store.previewAppTargetNodeAssignment(...assignment);
    const warned = preview.hasConflict && Boolean(preview.summaryZh?.trim());
    // Follow the same confirmation path as Index.onConfirmSharedNodeConflict.
    const result = store.setAppTargetNode(...assignment, self, Boolean(warned), preview.conflictSnapshotHash ?? '');
    if (!result.ok) {
      assert.ok(warned || /冲突|覆盖|手动|主节点|linkedin\.com|conflict|override/i.test(result.errorMessage),
        '拒绝指定时必须说明具体冲突');
      assert.deepEqual(target(compiled(resolution(open())), host), primary);
      t.diagnostic('指定被拦截，已提示冲突');
      return;
    }
    if (store.resolveEffectiveSplitConfig(self).requiresScopeConfirmation) {
      store.setScopeExpansionConfirmed(true, self);
    }
    const res = open().resolveEffectiveSplitConfig(self);
    if (!res.valid) {
      assert.ok(warned || /冲突|覆盖|手动|主节点|linkedin\.com|conflict|override/i.test(res.errorMessage),
        '无效配置应说明冲突原因');
      t.diagnostic('配置明确无效，已提示冲突');
      return;
    }
    const config = compiled(res);
    const pair = target(config, host);
    if (pair[0] !== 'proxy') {
      checkDedicated(config, pair);
      t.diagnostic('路由及 DNS 实际采用专用节点');
      return;
    }
    assert.deepEqual(pair, primary, '路由与 DNS 不应使用两个不同出口');
    assert.match(store.describeDedicatedNodeProxyConflictZh(linkedIn), /手动.*linkedin\.com.*仍走主节点/);
    const audit = res.twoLayerAudit.items.find(a => a.stableId === linkedIn);
    const rows = SplitPlainLanguagePresenter.buildPlainCustomRuleRows(res,
      { isSessionActive: true, hasReceipt: true, hasPendingChanges: false });
    const row = rows.find(r => r.stableId === linkedIn);
    const notice = [audit?.reasonZh, row?.detailLine, row?.statusBadge, row?.feasibleNextStep,
      preview.cannotSeparateNoticeZh, result.errorMessage].filter(Boolean).join(' ');
    const inactive = audit?.effective === false || audit?.partialEffective === true ||
      row?.isPartialEffective === true || row?.isEffective === false;
    const explicit = /手动代理|手动.{0,12}优先|主节点.{0,12}(优先|覆盖)|覆盖.{0,12}专用|冲突|manual proxy|overrid/i.test(notice);
    assert.ok(warned || inactive || explicit,
      host + ' 实际命中主节点 proxy / dns-remote，未提示专用节点被覆盖。' + notice);
    t.diagnostic(warned ? '事前已提示冲突' : inactive ? '专用节点标为未生效或部分生效' : '已明确提示手动代理优先');
  });
}

test('智能分流的常用网站同时校验首条生效的路由和 DNS，手动精确例外不影响子域', () => {
  const open = fixture();
  const store = open();
  applied(store.applySimpleSmartChoice(true, self));
  const cfg = compiled(confirmIfNeeded(store));
  for (const site of ['www.google.com', 'accounts.google.com', 'www.youtube.com', 'youtubei.googleapis.com',
    'i.ytimg.com', 'rr1.example.googlevideo.com', 'chatgpt.com', 'auth.openai.com', 'cdn.oaistatic.com']) {
    assert.deepEqual(target(cfg, site), primary, site);
  }
  for (const site of ['www.baidu.com', 'mp.weixin.qq.com', 'www.jd.com', 'www.taobao.com', 'www.alipay.com']) {
    assert.deepEqual(target(cfg, site), direct, site);
  }
  applied(store.addUserDomainException('accounts.google.com', 'direct', self, 'exact'));
  applied(store.addUserDomainException('www.baidu.com', 'proxy', self, 'exact'));
  confirmIfNeeded(store);
  const updated = compiled(resolution(open()));
  assert.deepEqual(target(updated, 'accounts.google.com'), direct);
  assert.deepEqual(target(updated, 'sub.accounts.google.com'), primary);
  assert.deepEqual(target(updated, 'www.baidu.com'), primary);
  assert.deepEqual(target(updated, 'sub.www.baidu.com'), direct);
});

for (const kind of ['exact', 'suffix']) {
  test('拒绝被直连父域完全覆盖的手动代理，保留旧规则与确认状态 — ' + kind, () => {
    const open = fixture();
    const store = open();
    applied(store.addUserDomainException('Google.COM.', 'direct', self));
    const before = confirmIfNeeded(store);
    assert.deepEqual(target(compiled(before), 'translate.google.com'), direct);
    const bad = store.addUserDomainException('Translate.GOOGLE.com.', 'proxy', self, kind);
    assert.equal(bad.ok, false);
    assert.match(bad.errorMessage, /直连|直接打开/);
    assert.equal(bad.affectedCount, 0);
    assert.equal(resolution(open()).confirmedScopeFingerprint, before.confirmedScopeFingerprint);
    assert.deepEqual(store.getUserProxyExactDomains(), []);
    assert.deepEqual(store.getUserProxyDomains(), []);
    applied(store.addUserDomainException('notgoogle.com', 'proxy', self, kind));
  });
}

test('编辑冲突时保留原代理，改写或移除唯一的父域直连时允许保存', () => {
  const open = fixture();
  const store = open();
  applied(store.addUserDomainException('google.com', 'direct', self));
  applied(store.addUserDomainException('www.baidu.com', 'proxy', self, 'exact'));
  confirmIfNeeded(store);
  const edit = store.updateUserDomainException('www.baidu.com', 'proxy', 'exact',
    'mail.google.com', 'proxy', 'suffix', self);
  assert.equal(edit.ok, false);
  assert.match(edit.errorMessage, /直连|直接打开/);
  assert.deepEqual(open().getUserProxyExactDomains(), ['www.baidu.com']);
  assert.deepEqual(target(compiled(resolution(open())), 'www.baidu.com'), primary);
  applied(store.updateUserDomainException('google.com', 'direct', 'suffix',
    'mail.google.com', 'proxy', 'exact', self));
  confirmIfNeeded(store);
  assert.deepEqual(open().getUserDirectDomains(), []);
  assert.deepEqual(open().getUserProxyExactDomains(), ['mail.google.com', 'www.baidu.com']);
});

test('同层改写与精确直连例外仍可用，不把只覆盖一个主机的例外误判为整条冲突', () => {
  const store = fixture()();
  applied(store.addUserDomainException('google.com', 'direct', self));
  assert.equal(store.addUserDomainException('google.com', 'proxy', self, 'exact').ok, false);
  applied(store.addUserDomainException('google.com', 'proxy', self));
  applied(store.addUserDomainException('google.com', 'direct', self, 'exact'));
  applied(store.addUserDomainException('google.com', 'proxy', self));
  const cfg = compiled(confirmIfNeeded(store));
  assert.deepEqual(target(cfg, 'google.com'), direct);
  assert.deepEqual(target(cfg, 'mail.google.com'), primary);
  applied(store.addUserDomainException('google.com', 'proxy', self, 'exact'));
  assert.deepEqual(store.getUserDirectExactDomains(), []);
});

test('Clash 导入不能用父域直连吞掉已有手动代理，也不能导入毫无效果的代理子域', () => {
  const open = fixture();
  const store = open();
  applied(store.addUserDomainException('accounts.google.com', 'proxy', self, 'exact'));
  applied(store.addUserDomainException('youtube.com', 'direct', self));
  confirmIfNeeded(store);
  const batch = store.importClashDomainRulesAtomically(['google.com', 'chatgpt.com'],
    ['api.chatgpt.com', 'notyoutube.com'], [], ['music.youtube.com', 'www.baidu.com'], self);
  assert.equal(batch.ok, true);
  assert.equal(batch.skippedConflictCount, 3);
  assert.equal(batch.addedProxySuffixCount, 1);
  assert.equal(batch.addedProxyExactCount, 1);
  assert.equal(batch.addedDirectSuffixCount, 1);
  confirmIfNeeded(store);
  const fresh = open();
  assert.deepEqual(fresh.getUserDirectDomains(), ['chatgpt.com', 'youtube.com']);
  const cfg = compiled(resolution(fresh));
  assert.deepEqual(target(cfg, 'accounts.google.com'), primary);
  assert.deepEqual(target(cfg, 'music.youtube.com'), direct);
  assert.deepEqual(target(cfg, 'api.chatgpt.com'), direct);
  assert.deepEqual(target(cfg, 'www.baidu.com'), primary);
});

test('local IP previews follow the two core private-address boundaries under global proxy',()=>{
  const {active,compare}=groupCase();
  const all={...active,routingPolicy:'global_proxy',ipv6CoverageState:'enabled_attached'};
  const direct=['0.0.0.0','10.0.0.1','169.254.0.1','127.0.0.1','172.16.0.1','192.168.0.1','224.0.0.1',
    '239.255.255.255','ff02::1','fffb::5','::ffff:224.0.0.1','fd88::1','fe80::a'];
  const other=['0.1.2.3','100.63.255.255','100.64.0.1','100.127.255.254','100.128.0.1','223.255.255.255',
    '240.0.0.1','::ffff:100.64.0.1','::ffff:0.1.2.3','feb::2','fec0::2'];
  const mismatch=[];
  for(const addr of direct.concat(other)){
    const predicted=compare(addr.includes(':')?'['+addr+']':addr,all,all).activeResult;
    if((predicted.priorityLayer==='lan_private')!==direct.includes(addr))mismatch.push(addr);
  }
  assert.deepEqual(mismatch,[]);
});

function liveScopeFixture(mode,exclusions){
  const tracker=new ActiveScopeReceiptTracker();
  const conn=ConnectionState.CONNECTED, generation=8, requestId='scope-current';
  const draft={valid:true,mode,blockedApplications:exclusions,trustedApplications:[],routingPolicy:'global_proxy',
    candidateScopeFingerprint:'exact-scope',requiresScopeConfirmation:false,summaryText:'synthetic'};
  const receipt={requestId,generation,extensionAlive:true,coreRunning:true,dataPlaneAttached:true,tunFd:21,
    lastErrorCode:0,lifecycleState:ExtensionLifecycleState.ACTIVE,phase:Stage1ProbePhase.TUN_PROBE_ACTIVE,
    activeSplitMode:mode,appliedScopeFingerprint:draft.candidateScopeFingerprint,appliedTrustedApplications:[],
    appliedSplitCount:exclusions.length,appliedRoutingPolicy:draft.routingPolicy};
  const reconcile=overrides=>tracker.reconcileFromRuntime(conn,generation,requestId,{...receipt,...overrides},
    {phase:Stage1ProbePhase.TUN_PROBE_ACTIVE});
  const compare=()=>tracker.compareWithDraft(conn,draft,true);
  return {reconcile,compare};
}
test('bypass exclusions require matching counts, fingerprints and no contradictory allow-list',()=>{
  const {reconcile,compare}=liveScopeFixture(SplitTunnelMode.BYPASS_LIST,['example.one','example.two']);
  for (const change of [{appliedSplitCount:0},{appliedSplitCount:1},{appliedSplitCount:3},
    {appliedScopeFingerprint:''},{appliedTrustedApplications:['example.one']}]){
    reconcile(change);
    assert.equal(compare().hasPendingChanges,true,JSON.stringify(change));
    reconcile({});
    assert.equal(compare().hasPendingChanges,false);
  }
});
test('all-app receipt with nonzero list or allow-list names cannot be verified as all apps',()=>{
  const {reconcile,compare}=liveScopeFixture(SplitTunnelMode.ALL_APPS,[]);
  for(const change of [{appliedSplitCount:1},{appliedTrustedApplications:['example.one']}]){
    reconcile(change);
    assert.equal(compare().hasPendingChanges,true,JSON.stringify(change));
  }
  reconcile({});
  assert.equal(compare().hasPendingChanges,false);
});
test('a late terminal callback for a different operation cannot erase a verified current scope',()=>{
  const {reconcile,compare}=liveScopeFixture(SplitTunnelMode.BYPASS_LIST,['example.one']);
  for(const lifecycleState of [ExtensionLifecycleState.ERROR,ExtensionLifecycleState.TEARDOWN_STARTED,ExtensionLifecycleState.DESTROYED]){
    reconcile({});
    reconcile({requestId:'older-attempt',lifecycleState});
    assert.equal(compare().hasReceipt,true,lifecycleState);
    reconcile({lifecycleState});
    assert.equal(compare().hasReceipt,false);
  }
});
