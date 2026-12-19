// Synthetic scopes only. Load the actual ArkTS store without a device or network.
import { after, test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const root = path.resolve(import.meta.dirname, '../../app/entry/src/main/ets');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'lf-simple-smart-'));
after(() => fs.rmSync(tmp, { recursive: true, force: true }));
const seen = new Set();
function compile(rel) {
  const target = path.join(tmp, rel + '.mjs');
  if (!seen.has(rel)) {
    seen.add(rel);
    const source = fs.readFileSync(path.join(root, rel + '.ets'), 'utf8');
    const js = stripTypeScriptTypes(source, { mode: 'transform' })
      .replace(/from\s+(['"])(\.[^'"]+)\1/g, (_, q, spec) => {
        compile(path.join(path.dirname(rel), spec));
        return 'from ' + q + spec + '.mjs' + q;
      });
    fs.mkdirSync(path.dirname(target), { recursive: true });
    fs.writeFileSync(target, js);
  }
  return pathToFileURL(target).href;
}
const { SplitTunnelStore: Store, SPLIT_TUNNEL_STORAGE_KEY: key } = await import(compile('core/SplitTunnelStore'));
const { InMemoryStorageBackend: Storage } = await import(compile('core/FileStorageBackend'));
const { VpnConfigRules } = await import(compile('common/VpnConfigRules'));
const { SplitScopeFingerprint } = await import(compile('common/SplitScopeFingerprint'));
const SELF = 'com.example.linkflow';
const BROWSER = 'com.huawei.hmos.browser';
const HOST = 'com.easy.hmos.abroad';
const TONG = 'com.droi.tong';
const THREE = [HOST, TONG, BROWSER];
const OTHER = 'com.example.reader';
const SMART = 'overseas_proxy';
const resolve = store => store.resolveEffectiveSplitConfig(SELF);
const check = result => assert.equal(result.ok, true, result.errorMessage);
const set = (store, enable) => check(store.applySimpleSmartChoice(enable, SELF));
function confirm(store) {
  store.setScopeExpansionConfirmed(true, SELF);
  assert.equal(resolve(store).valid, true);
}
function expectOn(store) {
  const scope = resolve(store);
  assert.equal(scope.valid, true);
  assert.equal(scope.scopeExpansionConfirmed, true);
  assert.equal(scope.requiresScopeConfirmation, false);
  assert.equal(scope.confirmedScopeFingerprint, scope.candidateScopeFingerprint);
  assert.equal(scope.manualPresetSelectionActive, true);
  assert.equal(scope.mode, 'ALLOW_LIST');
  assert.equal(scope.routingPolicy, SMART);
  assert.deepEqual(scope.trustedApplications.slice().sort(), THREE.slice().sort());
  assert.deepEqual(scope.blockedApplications, []);
  const descriptor = VpnConfigRules.buildProbeDescriptor({
    tunAddress: '10.88.0.2', prefixLength: 24, mtu: 1400, dnsAddresses: [],
    splitMode: scope.mode, splitBundleNames: scope.trustedApplications,
    includeSelfInSplit: false, isDefaultRoute: true, acceptIpv4: true, acceptIpv6: false
  }, SELF);
  assert.equal(descriptor.valid, true);
  assert.deepEqual(descriptor.trustedApplications.slice().sort(), THREE.slice().sort());
  assert.deepEqual(descriptor.blockedApplications, []);
  const canonical = SplitScopeFingerprint.canonicalize(scope.mode, descriptor.trustedApplications,
    descriptor.blockedApplications, SELF, scope.routingPolicy, scope.enabledServiceIds,
    scope.userProxyDomains, scope.userDirectDomains, scope.rawServiceNodeBindingKeys,
    scope.userProxyExactDomains, scope.userDirectExactDomains);
  assert.equal(SplitScopeFingerprint.computeFingerprint(canonical), scope.confirmedScopeFingerprint);
}
function expectBrowser(store) {
  const scope = resolve(store);
  assert.equal(scope.valid, true);
  assert.equal(scope.mode, 'ALLOW_LIST');
  assert.equal(scope.routingPolicy, SMART);
  assert.deepEqual(scope.trustedApplications, [BROWSER]);
  assert.equal(store.getSimpleSmartOffTarget(), 'browser');
  assert.equal(store.captureEditableSnapshot().simpleSmartOrigin, null);
}

test('only three distinct presets in an allow-list, independent of order', () => {
  const match = Store.isSimpleSmartScope;
  assert.equal(match('ALLOW_LIST', SMART, THREE.slice().reverse()), true);
  for (const names of [[], [HOST, TONG], [HOST, HOST, BROWSER], [...THREE, OTHER], [OTHER, TONG, BROWSER]]) {
    assert.equal(match('ALLOW_LIST', SMART, names), false);
  }
  assert.equal(match('ALL_APPS', SMART, THREE), false);
  assert.equal(match('BYPASS_LIST', SMART, THREE), false);
  assert.equal(match('ALLOW_LIST', 'global_proxy', THREE), false);
});

test('one atomic write per change, survives restart, consumes only the matching restore point', () => {
  const db = new Storage();
  const store = new Store(db);
  const start = db.writeCount;
  set(store, true);
  expectOn(store);
  assert.equal(db.writeCount, start + 1);
  const fresh = new Store(db);
  expectOn(fresh);
  assert.equal(fresh.getSimpleSmartOffTarget(), 'restore');
  assert.match(fresh.getSimpleSmartOffSummary(), /华为浏览器/);
  set(fresh, true);
  assert.equal(db.writeCount, start + 1);
  set(fresh, false);
  assert.equal(db.writeCount, start + 2);
  expectBrowser(new Store(db));
  set(fresh, false);
  assert.equal(db.writeCount, start + 2);
});

test('user-confirmed host-only global policy, websites, node pin and favorites survive a round trip', () => {
  const db = new Storage();
  const store = new Store(db);
  check(store.selectContainerHostPreset('easyabroad', true, 'global_proxy', true, SELF));
  check(store.addUserDomainException('example.org', 'direct', SELF));
  check(store.setAppException('cand_027_youtube', 'force_vpn', SELF));
  check(store.setAppTargetNode('cand_027_youtube', 'test_profile', 'synthetic', SELF));
  store.toggleFavorite('cand_027_youtube');
  confirm(store);
  const before = resolve(store);
  assert.deepEqual(before.trustedApplications, [HOST]);
  assert.ok(before.serviceNodeBindings.length > 0);
  const favorites = store.getFavoriteAppIds();
  const records = store.getManualPresetSelections();
  const preSafe = store.getPreSafePlanScopeSnapshot();
  set(store, true);
  const fresh = new Store(db);
  expectOn(fresh);
  assert.match(fresh.getSimpleSmartOffSummary(), /1 个应用.*全部通过节点/);
  assert.deepEqual(resolve(fresh).serviceNodeBindings, before.serviceNodeBindings);
  assert.deepEqual(resolve(fresh).userDirectDomains, ['example.org']);
  assert.deepEqual(fresh.getFavoriteAppIds(), favorites);
  assert.deepEqual(fresh.getPreSafePlanScopeSnapshot(), preSafe);
  set(fresh, false);
  const restored = new Store(db);
  assert.deepEqual(resolve(restored).trustedApplications, [HOST]);
  assert.equal(resolve(restored).routingPolicy, 'global_proxy');
  assert.deepEqual(resolve(restored).serviceNodeBindings, before.serviceNodeBindings);
  assert.deepEqual(restored.getManualPresetSelections(), records);
  assert.deepEqual(restored.getFavoriteAppIds(), favorites);
  assert.equal(restored.getSimpleSmartOffTarget(), 'browser');
});

test('legacy exact three in another order with no backup falls back to browser', () => {
  const db = new Storage();
  const store = new Store(db);
  check(store.selectContainerHostPreset('zhuoyitong', true, SMART, false, SELF));
  check(store.selectContainerHostPreset('easyabroad', true, SMART, false, SELF));
  confirm(store);
  const fresh = new Store(db);
  expectOn(fresh);
  assert.equal(fresh.getSimpleSmartOffTarget(), 'browser');
  set(fresh, false);
  expectBrowser(new Store(db));
});

for (const policy of [SMART, 'global_proxy', 'designated_only']) {
  test('explicitly restore prior all-app scope and policy ' + policy, () => {
    const db = new Storage();
    const store = new Store(db);
    check(store.enableAllAppsSmartMode(SELF));
    check(store.setRoutingPolicy(policy, SELF));
    confirm(store);
    const prior = store.getPreSafePlanScopeSnapshot();
    set(store, true);
    const fresh = new Store(db);
    expectOn(fresh);
    assert.equal(fresh.getSimpleSmartOffTarget(), 'restore');
    assert.match(fresh.getSimpleSmartOffSummary(), /全部应用/);
    assert.match(fresh.getSimpleSmartOffSummary('en'), /All apps on this phone/);
    assert.match(fresh.getSimpleSmartOffSummary('zh-Hant'), /全部應用/);
    assert.match(fresh.getSimpleSmartOffSummary(),
      policy === SMART ? /按网站/ : policy === 'global_proxy' ? /全部通过节点/ : /只有指定网站/);
    set(fresh, false);
    const restored = new Store(db);
    assert.equal(resolve(restored).valid, true);
    assert.equal(resolve(restored).mode, 'ALL_APPS');
    assert.equal(resolve(restored).routingPolicy, policy);
    assert.deepEqual(restored.getPreSafePlanScopeSnapshot(), prior);
    assert.equal(restored.getSimpleSmartOffTarget(), 'browser');
  });
}

test('a registered manual app is replaced, never appended, then restored in a bypass list', () => {
  const db = new Storage();
  const store = new Store(db);
  check(store.addManualApp(OTHER, 'Reader', true, SELF));
  store.setMode('BYPASS_LIST', false, SELF);
  confirm(store);
  const before = resolve(store);
  assert.ok(before.blockedApplications.includes(OTHER));
  set(store, true);
  const fresh = new Store(db);
  expectOn(fresh);
  assert.match(fresh.getSimpleSmartOffSummary(), /排除原来的 2 个应用/);
  set(fresh, false);
  const after = resolve(new Store(db));
  assert.equal(after.valid, true);
  assert.deepEqual(after.blockedApplications, before.blockedApplications);
  assert.equal(after.mode, 'BYPASS_LIST');
});

for (const enable of [true, false]) {
  test('an unrelated pending edit cannot be silently confirmed, enable=' + enable, () => {
    const db = new Storage();
    const store = new Store(db);
    if (!enable) set(store, true);
    check(store.addManualApp(OTHER, 'Reader', true, SELF));
    assert.equal(resolve(store).requiresScopeConfirmation, true);
    const before = store.captureEditableSnapshot();
    const disk = db.readText(key);
    const result = store.applySimpleSmartChoice(enable, SELF);
    assert.equal(result.ok, false);
    assert.equal(result.requiresConfirmation, true);
    assert.deepEqual(store.captureEditableSnapshot(), before);
    assert.equal(db.readText(key), disk);
    assert.equal(store.cancelPendingScopeExpansion(), true);
    if (!enable) {
      expectOn(store);
      assert.equal(store.getSimpleSmartOffTarget(), 'restore');
    }
  });

  for (const throws of [true, false]) {
    test('failed atomic save leaves disk and RAM unchanged with no rollback write, enable=' + enable +
      ', throws=' + throws, () => {
      const db = new Storage();
      const store = new Store(db);
      check(store.selectContainerHostPreset('easyabroad', true, 'global_proxy', true, SELF));
      confirm(store);
      if (!enable) set(store, true);
      const before = store.captureEditableSnapshot();
      const disk = db.readText(key);
      let attempts = 0;
      db.writeTextAtomic = () => {
        attempts++;
        if (throws) throw new Error('unavailable');
        return false;
      };
      assert.equal(store.applySimpleSmartChoice(enable, SELF).ok, false);
      assert.equal(attempts, 1);
      assert.equal(db.readText(key), disk);
      assert.deepEqual(store.captureEditableSnapshot(), before);
      assert.equal(store.getSimpleSmartOffTarget(), enable ? 'browser' : 'restore');
    });
  }
}

test('stale or partially corrupted exclusion lists cannot widen the restored scope', () => {
  for (const damage of [
    doc => { doc.manualApps = []; },
    doc => { doc.simpleSmartOrigin.selectedBundles.pop(); },
    doc => { doc.simpleSmartOrigin.mode = 'ALL_APPS'; },
    doc => { doc.simpleSmartOrigin.routingPolicy = 'global_proxy'; },
    doc => { doc.simpleSmartOrigin.manualPresetSelections = [null]; }
  ]) {
    const db = new Storage();
    const store = new Store(db);
    check(store.addManualApp(OTHER, 'Reader', true, SELF));
    store.setMode('BYPASS_LIST', false, SELF);
    confirm(store);
    set(store, true);
    const doc = JSON.parse(db.readText(key));
    damage(doc);
    db.writeTextAtomic(key, JSON.stringify(doc));
    const fresh = new Store(db);
    expectOn(fresh);
    assert.equal(fresh.getSimpleSmartOffTarget(), 'browser');
    assert.match(fresh.getSimpleSmartOffSummary(), /仅华为浏览器/);
    set(fresh, false);
    expectBrowser(new Store(db));
  }
});

test('reject self as preset without a disk write', () => {
  const db = new Storage();
  const store = new Store(db);
  const before = store.captureEditableSnapshot();
  const n = db.writeCount;
  assert.equal(store.applySimpleSmartChoice(true, HOST).ok, false);
  assert.equal(db.writeCount, n);
  assert.deepEqual(store.captureEditableSnapshot(), before);
});

test('retain a manual native app exception without appending its bundle to the three presets', () => {
  const db = new Storage();
  const store = new Store(db);
  const qq = 'com.example.demo.qq';
  check(store.setVerifiedIdentityOverrides([{
    stableId: 'cand_001_qq', bundleName: qq, sourceZh: '示例',
    verifiedDate: '2026-01-01', platformVersion: 'HarmonyOS'
  }], SELF));
  check(store.setAppException('cand_001_qq', 'force_vpn', SELF));
  confirm(store);
  const prior = resolve(store);
  assert.ok(prior.trustedApplications.includes(qq));
  const exceptions = store.getAppExceptions();
  set(store, true);
  const active = new Store(db);
  expectOn(active);
  assert.deepEqual(active.getAppExceptions(), exceptions);
  set(active, false);
  assert.deepEqual(resolve(new Store(db)).trustedApplications, prior.trustedApplications);
});

test('a rejected post-bind resolution never leaves a partial setting or writes a rollback', () => {
  for (const enable of [true, false]) {
    const db = new Storage();
    const store = new Store(db);
    check(store.selectContainerHostPreset('easyabroad', true, 'global_proxy', true, SELF));
    confirm(store);
    if (!enable) set(store, true);
    const before = store.captureEditableSnapshot();
    const prior = db.readText(key);
    const writes = db.writeCount;
    const realResolve = store.resolveEffectiveSplitConfig.bind(store);
    let calls = 0;
    store.resolveEffectiveSplitConfig = self => {
      const scope = realResolve(self);
      if (++calls === 2) {
        if (enable) scope.trustedApplications.push(OTHER);
        else scope.valid = false;
      }
      return scope;
    };
    assert.equal(store.applySimpleSmartChoice(enable, SELF).ok, false);
    assert.equal(db.readText(key), prior);
    assert.equal(db.writeCount, writes);
    assert.deepEqual(store.captureEditableSnapshot(), before);
  }
});

test('advanced changes retire an obsolete restore point after confirmation', () => {
  const db = new Storage();
  const store = new Store(db);
  store.setMode('ALL_APPS', true, SELF);
  set(store, true);
  assert.match(store.getSimpleSmartOffSummary(), /全部应用/);
  check(store.setRoutingPolicy('global_proxy', SELF));
  confirm(store);
  check(store.setRoutingPolicy(SMART, SELF));
  confirm(store);
  const fresh = new Store(db);
  expectOn(fresh);
  assert.equal(fresh.getSimpleSmartOffTarget(), 'browser');
  set(fresh, false);
  expectBrowser(new Store(db));
});
