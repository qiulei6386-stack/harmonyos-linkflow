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
const { RulePackManager } = await import(ets + 'core/RulePackManager.ets');
const { InMemoryStorageBackend } = await import(ets + 'core/FileStorageBackend.ets');
const { SplitTunnelMode } = await import(ets + 'common/ProbeModels.ets');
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
