// Comprehensive regression suite for LinkFlow RC1 (2026-12-19):
// - Pillar 1: Simplified single-status Split-Tunnel UX (no 3-badge stacking, immediate clear on disconnect,
//             honest detail disclosures, clear mode phrasing, unified Home/SplitTunnel accessibility copy, zero jargon).
// - Pillar 2: Smart split-tunnel routing (domains/DNS/IPv6/LAN/per-app dedicated nodes/specificity/rollback/restart),
//             duplicate-scan coalescing (15s auto cooldown + genuine foreground invalidation), honest not_found wording.
// - Pillar 3: Formal UI cleanup (zero dev/probe/beta tone), no engineering page, real bundleManager version read
//             with fail-safe '版本未获取' (never hardcoded '1.0.0'), Privacy/Permission disclosure matching module.json5,
//             exact third_party/licenses/ paths, verified test distribution bundleName/versionName, and RC checklist doc.
// - Pillar 4: ui_vpn_control.json single-write sync to CONNECTED (zero redundant writes, refuses STOP/error/stale gen),
//             NO_VPN stale control cleanup, screen-off timer stop & idle allocation guards, and updated acceptance plan.
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { assertLabel } from './localized_ui_assert.mjs';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

let tmpDir = '';
let ProbeModels;
let VpnStateReconciler;
let SplitTunnelStoreMod;
let SplitPlainLanguagePresenterMod;
let ActiveScopeReceiptTrackerMod;
let ProfileConfigManagerMod;
let SmartRoutingRulesMod;
let AppVisibilityRefreshCoordinatorMod;
let ContainerHostPresetMod;
let NotificationCardFormatterMod;

function transpileRelFile(relPath, targetRoot) {
  const srcPath = path.join(ETS_ROOT, relPath);
  const raw = fs.readFileSync(srcPath, 'utf8');
  const stripped = stripTypeScriptTypes(raw, { mode: 'transform' });
  const rewritten = stripped.replace(
    /from\s+(['"])(\.[^'"]+)\1/g,
    (_m, q, rel) => `from ${q}${rel.endsWith('.mjs') ? rel : `${rel}.mjs`}${q}`
  );
  const outRel = relPath.replace(/\.ets$/, '.mjs');
  const outPath = path.join(targetRoot, outRel);
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, rewritten, 'utf8');
  return outPath;
}

function extractMethods(relPath, names, scopeBindings) {
  const lines = fs.readFileSync(path.join(ETS_ROOT, relPath), 'utf8').split('\n');
  const body = names.map((name) => {
    const start = lines.findIndex((s) => /^  (public|private) (async )?/.test(s) && s.includes(' ' + name + '('));
    const end = lines.indexOf('  }', start + 1);
    assert.ok(start >= 0 && end > start, `Method not found: ${relPath}/${name}`);
    return lines.slice(start, end + 1).join('\n');
  }).join('\n');
  const js = stripTypeScriptTypes('class Extracted {\n' + body + '\n}', { mode: 'transform' });
  return Function(...Object.keys(scopeBindings), '"use strict";\n' + js + '\nreturn Extracted;')(...Object.values(scopeBindings));
}

class MemoryStorage {
  constructor() { this.map = new Map(); }
  readText(key) { return this.map.has(key) ? this.map.get(key) : null; }
  writeTextAtomic(key, content) { this.map.set(key, content); return true; }
  deleteKey(key) { this.map.delete(key); }
}

const SELF_BUNDLE = 'com.linkflow.harmonyos.probe';
const DROITONG_BUNDLE = 'com.droi.tong';
const EASYABROAD_BUNDLE = 'com.easy.hmos.abroad';

function makeProfile(id, label, server) {
  return {
    profileId: id,
    label,
    protocol: 'vless',
    server,
    serverPort: 443,
    credential: '11111111-2222-4333-8444-555555555555',
    tlsEnabled: true,
    serverName: 'www.example.com',
    cipherMethod: 'aes-128-gcm',
    alterId: 0,
    reality: {
      publicKey: 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef0123456789_',
      shortId: 'a1b2c3d4',
      fingerprint: 'chrome',
      flow: 'xtls-rprx-vision'
    }
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-rc1-'));
  const probePath = transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  transpileRelFile('common/PresetCatalog.ets', tmpDir);
  transpileRelFile('common/VpnConfigRules.ets', tmpDir);
  transpileRelFile('common/SplitScopeFingerprint.ets', tmpDir);
  const reconcilerPath = transpileRelFile('common/VpnStateReconciler.ets', tmpDir);
  transpileRelFile('core/FileStorageBackend.ets', tmpDir);
  const smartPath = transpileRelFile('core/SmartRoutingRules.ets', tmpDir);
  transpileRelFile('core/AppSearchCatalogData.ets', tmpDir);
  transpileRelFile('core/AppSearchEngine.ets', tmpDir);
  transpileRelFile('core/HarmonyNativeAppProbeCatalog.ets', tmpDir);
  const hostPath = transpileRelFile('core/ContainerHostPreset.ets', tmpDir);
  const trackerPath = transpileRelFile('core/ActiveScopeReceiptTracker.ets', tmpDir);
  transpileRelFile('core/PresetCardStatusFormatter.ets', tmpDir);
  transpileRelFile('core/SplitServiceNodeRules.ets', tmpDir);
  const splitPath = transpileRelFile('core/SplitTunnelStore.ets', tmpDir);
  const plainPath = transpileRelFile('core/SplitPlainLanguagePresenter.ets', tmpDir);
  transpileRelFile('core/MiniBoxRoutingCompiler.ets', tmpDir);
  const profileCfgPath = transpileRelFile('core/ProfileConfigManager.ets', tmpDir);
  const visCoordPath = transpileRelFile('core/AppVisibilityRefreshCoordinator.ets', tmpDir);
  const notifFmtPath = transpileRelFile('core/NotificationCardFormatter.ets', tmpDir);

  ProbeModels = await import(pathToFileURL(probePath).href);
  ({ VpnStateReconciler } = await import(pathToFileURL(reconcilerPath).href));
  SmartRoutingRulesMod = await import(pathToFileURL(smartPath).href);
  ContainerHostPresetMod = await import(pathToFileURL(hostPath).href);
  ActiveScopeReceiptTrackerMod = await import(pathToFileURL(trackerPath).href);
  SplitTunnelStoreMod = await import(pathToFileURL(splitPath).href);
  SplitPlainLanguagePresenterMod = await import(pathToFileURL(plainPath).href);
  ProfileConfigManagerMod = await import(pathToFileURL(profileCfgPath).href);
  AppVisibilityRefreshCoordinatorMod = await import(pathToFileURL(visCoordPath).href);
  NotificationCardFormatterMod = await import(pathToFileURL(notifFmtPath).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Pillar 1: Simplified Single-Status Split-Tunnel UX & Accessibility', () => {
  it('buildPresetAppCardStatus emits ONE primary status across all 8 states, clears active badge on disconnect, and never leaks forbidden jargon', () => {
    const { SplitPlainLanguagePresenter, NORMAL_PAGE_FORBIDDEN_JARGON } = SplitPlainLanguagePresenterMod;

    const assertNoJargon = (label, text) => {
      for (const bad of NORMAL_PAGE_FORBIDDEN_JARGON) {
        assert.equal(text.includes(bad), false, `${label} must not contain "${bad}": ${text}`);
      }
    };

    const cases = [
      {
        name: 'disconnected selected',
        input: {
          displayName: '卓易通',
          selected: true,
          appliedInActiveSession: false,
          entryStatus: 'no_probe',
          isConnected: false,
          hasVerifiedReceipt: false,
          hasPendingChanges: false,
          requiresScopeConfirmation: false,
          isVerifyingConnection: false,
          isReattachTimedOut: false,
          isContainerHost: true
        },
        expectPrimary: '已选择，连接后生效',
        expectTone: 'pending'
      },
      {
        name: 'connected verified active',
        input: {
          displayName: '卓易通',
          selected: true,
          appliedInActiveSession: true,
          entryStatus: 'no_probe',
          isConnected: true,
          hasVerifiedReceipt: true,
          hasPendingChanges: false,
          requiresScopeConfirmation: false,
          isVerifyingConnection: false,
          isReattachTimedOut: false,
          isContainerHost: true
        },
        expectPrimary: '已为卓易通开启分流',
        expectTone: 'active'
      },
      {
        name: 'connected pending reconnect edit',
        input: {
          displayName: '卓易通',
          selected: true,
          appliedInActiveSession: true,
          entryStatus: 'no_probe',
          isConnected: true,
          hasVerifiedReceipt: true,
          hasPendingChanges: true,
          requiresScopeConfirmation: false,
          isVerifyingConnection: false,
          isReattachTimedOut: false,
          isContainerHost: true
        },
        expectPrimary: '已修改，重连后生效',
        expectTone: 'warn'
      },
      {
        name: 'reattach timed out / unverifiable',
        input: {
          displayName: '卓易通',
          selected: true,
          appliedInActiveSession: false,
          entryStatus: 'no_probe',
          isConnected: false,
          hasVerifiedReceipt: false,
          hasPendingChanges: false,
          requiresScopeConfirmation: false,
          isVerifyingConnection: false,
          isReattachTimedOut: true,
          isContainerHost: true
        },
        expectPrimary: '未能确认，请重新检查',
        expectTone: 'warn'
      },
      {
        name: 'verifying connection',
        input: {
          displayName: '卓易通',
          selected: true,
          appliedInActiveSession: false,
          entryStatus: 'no_probe',
          isConnected: false,
          hasVerifiedReceipt: false,
          hasPendingChanges: false,
          requiresScopeConfirmation: false,
          isVerifyingConnection: true,
          isReattachTimedOut: false,
          isContainerHost: true
        },
        expectPrimary: '正在核对连接',
        expectTone: 'pending'
      },
      {
        name: 'awaiting scope confirmation',
        input: {
          displayName: '出境易',
          selected: true,
          appliedInActiveSession: false,
          entryStatus: 'no_probe',
          isConnected: false,
          hasVerifiedReceipt: false,
          hasPendingChanges: false,
          requiresScopeConfirmation: true,
          isVerifyingConnection: false,
          isReattachTimedOut: false,
          isContainerHost: true
        },
        expectPrimary: '待确认范围',
        expectTone: 'warn'
      },
      {
        name: 'unselected with reachable entry',
        input: {
          displayName: 'QQ',
          selected: false,
          appliedInActiveSession: false,
          entryStatus: 'entry_reachable',
          isConnected: false,
          hasVerifiedReceipt: false,
          hasPendingChanges: false,
          requiresScopeConfirmation: false,
          isVerifyingConnection: false,
          isReattachTimedOut: false,
          isContainerHost: false
        },
        expectPrimary: '已检测到入口',
        expectTone: 'active'
      },
      {
        name: 'unselected no probe',
        input: {
          displayName: '出境易',
          selected: false,
          appliedInActiveSession: false,
          entryStatus: 'no_probe',
          isConnected: false,
          hasVerifiedReceipt: false,
          hasPendingChanges: false,
          requiresScopeConfirmation: false,
          isVerifyingConnection: false,
          isReattachTimedOut: false,
          isContainerHost: true
        },
        expectPrimary: '未选择',
        expectTone: 'muted'
      }
    ];

    for (const c of cases) {
      const st = SplitPlainLanguagePresenter.buildPresetAppCardStatus(c.input);
      assert.equal(st.primaryStatusText, c.expectPrimary, `[${c.name}] unexpected primary status`);
      assert.equal(st.tone, c.expectTone, `[${c.name}] unexpected tone`);
      assert.ok(st.detailNote.length > 0, `[${c.name}] detailNote must be populated`);
      assert.ok(st.nextStepText.length > 0, `[${c.name}] nextStepText must be populated`);
      assert.ok(st.accessibilityLabel.includes(c.input.displayName) && st.accessibilityLabel.includes(c.expectPrimary));
      assertNoJargon(`${c.name} primary`, st.primaryStatusText);
      assertNoJargon(`${c.name} detail`, st.detailNote);
      assertNoJargon(`${c.name} nextStep`, st.nextStepText);
      assertNoJargon(`${c.name} a11y`, st.accessibilityLabel);
    }

    // Active container status MUST explicitly keep applied rule vs unverified traffic & child-app boundary separate in detailNote
    const activeDroi = SplitPlainLanguagePresenter.buildPresetAppCardStatus(cases[1].input);
    assert.match(activeDroi.detailNote, /系统可能查不到安装状态，仍可手动选择/);
    assert.match(activeDroi.detailNote, /分流规则已应用，实际流量覆盖尚未单独验证/);
    assert.match(activeDroi.detailNote, /容器内部分应用或独立进程可能不走当前分流/);
  });

  it('SplitTunnelStore.getSelectablePresetApps never stacks badges and drops active status immediately when disconnected', () => {
    const store = new SplitTunnelStoreMod.SplitTunnelStore(new MemoryStorage());
    store.selectContainerHostPreset('droitong', true, 'global_proxy', true, SELF_BUNDLE);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    const active = store.getSelectablePresetApps('卓易通', new Map(), [DROITONG_BUNDLE], true, true, false, false, false, false)[0];
    assert.equal(active.primaryStatusLabelZh, '已为卓易通开启分流');
    assert.deepEqual(active.statusBadges, ['已为卓易通开启分流']);
    assert.match(active.detailNoteZh, /分流规则已应用，实际流量覆盖尚未单独验证/);

    const pendingEdit = store.getSelectablePresetApps('卓易通', new Map(), [DROITONG_BUNDLE], true, true, true, false, false, false)[0];
    assert.equal(pendingEdit.primaryStatusLabelZh, '已修改，重连后生效');
    assert.deepEqual(pendingEdit.statusBadges, ['已修改，重连后生效']);

    const verifying = store.getSelectablePresetApps('卓易通', new Map(), [], false, false, false, false, true, false)[0];
    assert.equal(verifying.primaryStatusLabelZh, '正在核对连接');

    const timedOut = store.getSelectablePresetApps('卓易通', new Map(), [], false, false, false, false, false, true)[0];
    assert.equal(timedOut.primaryStatusLabelZh, '未能确认，请重新检查');

    // Disconnecting removes active status immediately
    const disconnected = store.getSelectablePresetApps('卓易通', new Map(), [], false, false, false, false, false, false)[0];
    assert.equal(disconnected.primaryStatusLabelZh, '已选择，连接后生效');
    assert.equal(disconnected.appliedInActiveSession, false);
  });

  it('Mode copy clearly distinguishes auto ("按网站自动选择直连或 VPN"), selected-apps all-proxy ("所选应用都走 VPN"), ALL_APPS ("全机应用"), and BYPASS_LIST ("绕过名单")', () => {
    const { SplitTunnelMode } = ProbeModels;
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    // 1. Default browser auto
    const sAuto = new SplitTunnelStore(new MemoryStorage());
    const pAuto = SplitPlainLanguagePresenter.buildPlainSummary(
      sAuto.resolveEffectiveSplitConfig(SELF_BUNDLE), true, true, sAuto.getAllApps(), sAuto.getKnownBundleNameMap()
    );
    assert.match(pAuto.routingBehaviorLine, /按网站自动选择直连或 VPN/);
    assert.equal(pAuto.lifecycleBadge, '已为华为浏览器开启分流');
    assert.ok(pAuto.nextActionLine.length > 0 && pAuto.accessibilitySummary.includes('已为华为浏览器开启分流'));

    // 2. Selected host (卓易通) all-proxy
    const sHost = new SplitTunnelStore(new MemoryStorage());
    sHost.selectContainerHostPreset('droitong', true, 'global_proxy', true, SELF_BUNDLE);
    sHost.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const pHost = SplitPlainLanguagePresenter.buildPlainSummary(
      sHost.resolveEffectiveSplitConfig(SELF_BUNDLE), true, true, sHost.getAllApps(), sHost.getKnownBundleNameMap()
    );
    assert.equal(pHost.headline, '所选应用都走 VPN');
    assert.equal(pHost.lifecycleBadge, '已为卓易通开启分流');
    assert.match(pHost.routingBehaviorLine, /所选应用都走 VPN/);

    // 3. ALL_APPS vs BYPASS_LIST clearly distinct
    const sAll = new SplitTunnelStore(new MemoryStorage());
    sAll.setMode(SplitTunnelMode.ALL_APPS, false, SELF_BUNDLE);
    sAll.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const pAll = SplitPlainLanguagePresenter.buildPlainSummary(
      sAll.resolveEffectiveSplitConfig(SELF_BUNDLE), true, true, sAll.getAllApps(), sAll.getKnownBundleNameMap()
    );
    assert.match(pAll.compactTag, /全机应用/);
    assert.equal(pAll.lifecycleBadge, '已为全机应用开启分流');

    const sBypass = new SplitTunnelStore(new MemoryStorage());
    sBypass.setMode(SplitTunnelMode.BYPASS_LIST, false, SELF_BUNDLE);
    sBypass.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const pBypass = SplitPlainLanguagePresenter.buildPlainSummary(
      sBypass.resolveEffectiveSplitConfig(SELF_BUNDLE), true, true, sBypass.getAllApps(), sBypass.getKnownBundleNameMap()
    );
    assert.match(pBypass.compactTag, /绕过名单/);
    assert.equal(pBypass.lifecycleBadge, '已按绕过名单开启分流');

    // HomeTabView & SplitTunnelTabView both expose accessibilityText / accessibilityDescription
    const homeSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'HomeTabView.ets'), 'utf8');
    const splitSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'), 'utf8');
    assert.ok(homeSrc.includes('.accessibilityText(') && homeSrc.includes('.accessibilityDescription('));
    assert.ok(splitSrc.includes('this.displayedPrimarySummary().accessibilitySummary'));
    assert.ok(splitSrc.includes('status.accessibilityLabel'));
  });
});

describe('Pillar 2: Smart Split-Tunnel Routing, Scan Coalescing, Specificity & Rollback Regressions', () => {
  it('AppVisibilityRefreshCoordinator coalesces duplicate auto scans within 15s, refreshes after foreground invalidation, and always honors manual refresh', async () => {
    let fakeNow = 1_000_000;
    let probeInvocations = 0;
    const coord = new AppVisibilityRefreshCoordinatorMod.AppVisibilityRefreshCoordinator(
      12,
      15000,
      () => fakeNow
    );

    const canOpenFn = (link) => {
      probeInvocations++;
      return link.startsWith('mqq://');
    };

    // 1. Cold-start automatic scan executes full probe batches
    assert.equal(coord.canReuseFreshAutoResult(), false);
    const r1 = await coord.refreshAsync(canOpenFn, { forceManual: false });
    assert.equal(r1.completed, true);
    assert.equal(r1.deduplicated, false);
    assert.ok(r1.batchesExecuted >= 1);
    const firstCalls = probeInvocations;
    assert.ok(firstCalls > 0);
    assert.equal(coord.canReuseFreshAutoResult(), true);

    // 2. Back-to-back automatic call 2s later (e.g. cold-start aboutToAppear -> onPageShow -> tab switch) reuses cached result
    fakeNow += 2000;
    const r2 = await coord.refreshAsync(canOpenFn, { forceManual: false });
    assert.equal(r2.completed, true);
    assert.equal(r2.deduplicated, true);
    assert.equal(r2.batchesExecuted, 0);
    assert.equal(probeInvocations, firstCalls, 'Duplicate automatic scan within cooldown MUST NOT run IPC again');

    // 3. Genuine background -> foreground return invalidates cooldown and runs a fresh scan
    coord.invalidateAutoRefreshCooldown();
    assert.equal(coord.canReuseFreshAutoResult(), false);
    const r3 = await coord.refreshAsync(canOpenFn, { forceManual: false });
    assert.equal(r3.completed, true);
    assert.equal(r3.deduplicated, false);
    assert.ok(probeInvocations > firstCalls);
    const secondCalls = probeInvocations;

    // 4. Manual refresh ALWAYS bypasses cooldown immediately
    fakeNow += 500;
    const r4 = await coord.refreshAsync(canOpenFn, { forceManual: true });
    assert.equal(r4.completed, true);
    assert.equal(r4.deduplicated, false);
    assert.ok(probeInvocations > secondCalls);
    const thirdCalls = probeInvocations;

    // 5. After 15s cooldown naturally expires, next auto scan runs again
    fakeNow += 15001;
    assert.equal(coord.canReuseFreshAutoResult(), false);
    const r5 = await coord.refreshAsync(canOpenFn, { forceManual: false });
    assert.equal(r5.completed, true);
    assert.equal(r5.deduplicated, false);
    assert.ok(probeInvocations > thirdCalls);
  });

  it('Domain, DNS, IPv6, LAN bypass, dedicated nodes (A vs B and reverse), specificity ordering, empty-allowlist refusal & cold restart', () => {
    const { SplitTunnelMode } = ProbeModels;
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { ProfileConfigManager } = ProfileConfigManagerMod;

    const storage = new MemoryStorage();
    const store = new SplitTunnelStore(storage);
    const nodeA = makeProfile('p_us', '美国节点', 'us.example.invalid');
    const nodeB = makeProfile('p_sg', '新加坡节点', 'sg.example.invalid');
    const mainNode = makeProfile('p_main', '主节点', 'main.example.invalid');

    // Search aliases for Google Search & Google Translate (no manual bundleName input)
    const searchCand = store.searchCatalogApps('Google', 'all').find((x) => x.candidate.linkedServiceIds.includes('google_search'));
    const transCand = store.searchCatalogApps('谷歌翻译', 'all').find((x) => x.candidate.linkedServiceIds.includes('google_translate'));
    assert.ok(searchCand && transCand, 'Google Search & Google Translate must be searchable by common names');

    // Parent and subdomain rules overlap. Require explicit confirmation before
    // exercising both priority orders and cross-checking their DNS rules.
    const assignNode = (id, profile, expectOverlap) => {
      const args = [id, profile.profileId, profile.label, SELF_BUNDLE];
      const preview = store.previewAppTargetNodeAssignment(id, profile.profileId, profile.label);
      assert.equal(preview.hasConflict, expectOverlap);
      const first = store.setAppTargetNode(...args);
      if (!expectOverlap) return assert.equal(first.ok, true);
      assert.equal(first.ok, false);
      assert.equal(first.requiresConfirmation, true);
      assert.ok(preview.conflictSnapshotHash.length > 0);
      const confirmed = store.setAppTargetNode(...args, true, preview.conflictSnapshotHash);
      assert.equal(confirmed.ok, true, confirmed.errorMessage);
    };

    // Assign Google Search -> Node A, Google Translate -> Node B
    assert.equal(store.setAppException(searchCand.candidate.stableId, 'force_vpn', SELF_BUNDLE).ok, true);
    assignNode(searchCand.candidate.stableId, nodeA, false);
    assert.equal(store.setAppException(transCand.candidate.stableId, 'force_vpn', SELF_BUNDLE).ok, true);
    assignNode(transCand.candidate.stableId, nodeB, true);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    const buildCfg = (st) => {
      const res = st.resolveEffectiveSplitConfig(SELF_BUNDLE);
      assert.equal(res.valid, true);
      const bindings = res.serviceNodeBindings || [];
      assert.ok(bindings.length >= 2, 'Both Search and Translate must produce serviceNodeBindings');
      const profileMap = new Map([
        [nodeA.profileId, nodeA],
        [nodeB.profileId, nodeB]
      ]);
      const seenExtra = new Set();
      const extraOutbounds = [];
      const serviceAssignments = bindings.map((b) => {
        if (!seenExtra.has(b.profileId) && profileMap.has(b.profileId)) {
          seenExtra.add(b.profileId);
          extraOutbounds.push({
            profileId: b.profileId,
            outboundTag: b.outboundTag,
            dnsServerTag: b.dnsServerTag,
            profile: profileMap.get(b.profileId)
          });
        }
        return {
          serviceId: b.serviceId,
          profileId: b.profileId,
          profileName: b.profileName,
          outboundTag: b.outboundTag,
          dnsServerTag: b.dnsServerTag
        };
      });
      const built = ProfileConfigManager.buildSingBoxConfig(
        mainNode,
        ProfileConfigManager.createDefaultDnsPolicy(),
        { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: res.mode, splitBundleNames: res.trustedApplications },
        {
          routingPolicy: res.routingPolicy,
          enabledServiceIds: res.effectiveServiceIds,
          userDirectDomains: res.userDirectDomains,
          userProxyDomains: res.userProxyDomains,
          enableIpv6Rules: true,
          serviceOutboundAssignments: serviceAssignments
        },
        st.getServiceGroupsDocument(),
        '/data/storage/el2/base/files/rules/cn_domains.json',
        '/data/storage/el2/base/files/rules/cn_ip.json',
        extraOutbounds
      );
      assert.equal(built.valid, true, built.validation ? built.validation.errors.join('; ') : '');
      const recheck = ProfileConfigManager.validateConfigJson(built.configJson);
      assert.equal(recheck.valid, true, recheck.errors.join('; '));
      return {
        cfg: JSON.parse(built.configJson),
        tagA: bindings.find((b) => b.profileId === nodeA.profileId).outboundTag,
        tagB: bindings.find((b) => b.profileId === nodeB.profileId).outboundTag
      };
    };

    const { cfg: cfgAB, tagA, tagB } = buildCfg(store);
    assert.notEqual(tagA, tagB);
    // Verify LAN private bypass + IPv6 CN bypass + DNS separation
    assert.ok(cfgAB.route.rules.some((r) => r.ip_is_private === true && r.outbound === 'direct'), 'LAN private IPs must bypass VPN');
    assert.equal(cfgAB.dns.final, 'dns-remote', 'Foreign DNS must resolve via remote DNS');
    assert.ok(cfgAB.dns.rules.some((r) => r.server === 'dns-direct'), 'CN domains must resolve via dns-direct');

    // Verify specificity in both route.rules and dns.rules (resolving inline rule_sets in exact evaluation order):
    // translate.google.com and translate.googleapis.com MUST match Node B BEFORE google.com matches Node A
    const matchEntry = (entry, domain) => {
      if (Array.isArray(entry.domain) && entry.domain.includes(domain)) return true;
      if (Array.isArray(entry.domain_suffix)) {
        for (const suf of entry.domain_suffix) {
          if (domain === suf || domain.endsWith('.' + suf)) return true;
        }
      }
      return false;
    };
    const matchRule = (rule, rsMap, domain) => {
      if (matchEntry(rule, domain)) return true;
      if (Array.isArray(rule.rule_set)) {
        for (const tag of rule.rule_set) {
          const rs = rsMap.get(tag);
          if (rs && Array.isArray(rs.rules) && rs.rules.some((e) => matchEntry(e, domain))) {
            return true;
          }
        }
      }
      return false;
    };
    const findFirstDomainOutbound = (cfg, domain) => {
      const rsMap = new Map((cfg.route.rule_set || []).map((rs) => [rs.tag, rs]));
      for (const r of cfg.route.rules) {
        if (r.outbound && matchRule(r, rsMap, domain)) return r.outbound;
      }
      return null;
    };
    const findFirstDnsServer = (cfg, domain) => {
      const rsMap = new Map((cfg.route.rule_set || []).map((rs) => [rs.tag, rs]));
      for (const r of cfg.dns.rules || []) {
        if (r.server && matchRule(r, rsMap, domain)) return r.server;
      }
      return cfg.dns.final;
    };

    const outTransAB = findFirstDomainOutbound(cfgAB, 'translate.google.com');
    const outTransApiAB = findFirstDomainOutbound(cfgAB, 'translate.googleapis.com');
    const outSearchAB = findFirstDomainOutbound(cfgAB, 'www.google.com');
    assert.equal(outTransAB, tagB, 'Translate must hit Singapore node (not hijacked by google.com)');
    assert.equal(outTransApiAB, tagB, 'translate.googleapis.com must follow Translate node');
    assert.equal(outSearchAB, tagA, 'Google Search must hit US node');
    assert.notEqual(
      findFirstDnsServer(cfgAB, 'translate.google.com'),
      findFirstDnsServer(cfgAB, 'www.google.com'),
      'DNS specificity must mirror route specificity for dedicated nodes'
    );

    // Reverse assignment: Google Search -> Node B, Google Translate -> Node A
    assignNode(searchCand.candidate.stableId, nodeB, false);
    assignNode(transCand.candidate.stableId, nodeA, true);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const { cfg: cfgBA } = buildCfg(store);
    assert.equal(findFirstDomainOutbound(cfgBA, 'translate.google.com'), tagA, 'Reversed Translate must hit Node A');
    assert.equal(findFirstDomainOutbound(cfgBA, 'www.google.com'), tagB, 'Reversed Search must hit Node B');

    // Cold restart preserves selections & dedicated nodes
    const reopened = new SplitTunnelStore(storage);
    const { cfg: cfgReopened } = buildCfg(reopened);
    assert.equal(findFirstDomainOutbound(cfgReopened, 'translate.google.com'), tagA);
    assert.equal(findFirstDomainOutbound(cfgReopened, 'www.google.com'), tagB);

    // Empty ALLOW_LIST must fail closed and NEVER silently widen to ALL_APPS
    const emptyStore = new SplitTunnelStore(new MemoryStorage());
    emptyStore.toggleAppSelection('com.huawei.hmos.browser', SELF_BUNDLE);
    const emptyRes = emptyStore.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(emptyRes.valid, false);
    assert.equal(emptyRes.mode, SplitTunnelMode.ALLOW_LIST);
    assert.equal(emptyRes.errorCode, 'ERR_SPLIT_ALLOW_LIST_EMPTY');

    // SplitTunnelTabView never mislabels not_found as 未安装
    const splitSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'), 'utf8');
    assert.equal(splitSrc.includes("'本机未安装'"), false, 'Must not mislabel not_found as 本机未安装');
    assert.equal(splitSrc.includes("'未安装'"), false, 'Must not mislabel not_found as 未安装');
    assert.ok(splitSrc.includes('系统暂未查到打开入口'));
  });
});

describe('Pillar 3: Formal UI Cleanup, Real Version Read, Privacy/License Paths & RC Readiness', () => {
  it('Formal UI screens and presenters contain ZERO dev/probe/beta tone while retaining useful user actions (检查连接 / 测速)', () => {
    const filesToAudit = [
      'ui/HomeTabView.ets',
      'ui/SplitTunnelTabView.ets',
      'ui/SettingsTabView.ets',
      'ui/ProfilesTabView.ets',
      'ui/TrafficStatsView.ets',
      'ui/DiagnosticsLogView.ets',
      'core/NotificationCardFormatter.ets',
      'core/ContainerHostPreset.ets',
      'core/SplitPlainLanguagePresenter.ets'
    ];
    const forbiddenDevPhrases = [
      '已在测试机核对',
      '无公开入口探针',
      "'无探针'",
      '尚未校验 Stage 2'
    ];
    for (const rel of filesToAudit) {
      const src = fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
      for (const bad of forbiddenDevPhrases) {
        assert.equal(src.includes(bad), false, `Formal file ${rel} must not contain dev/probe wording: ${bad}`);
      }
    }

    const homeSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'HomeTabView.ets'), 'utf8');
    const profilesSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'ProfilesTabView.ets'), 'utf8');
    assertLabel(homeSrc, 'homeVerifyAction', '检查连接', 'Button(this.t().homeVerifyAction)');
    const batchToggle = 'Button(this.batchLatencyRunning && !this.smartPickRunning ? this.t().profilesBatchTestCancel : this.t().profilesBatchTestAction)';
    assertLabel(profilesSrc, 'profilesBatchTestAction', '批量测速', batchToggle);
    assertLabel(profilesSrc, 'profilesBatchTestCancel', '停止测速', batchToggle);
    const batchButton = profilesSrc.slice(profilesSrc.indexOf(batchToggle), profilesSrc.indexOf('Button(this.smartPickRunning ?', profilesSrc.indexOf(batchToggle)));
    assert.ok(batchButton.includes('.enabled(!this.smartPickRunning &&'), 'Speed checks must not interrupt smart selection');
    assert.ok(batchButton.includes('this.onStartBatchLatencyTest(this.getCurrentVisibleProfileIds(), this.t().profilesTestFilteredScope)'));
    assert.ok(batchButton.includes('this.onCancelBatchLatencyTest()'));
    const localizedUi = fs.readFileSync(path.join(ETS_ROOT, 'core', 'LocaleManager.ets'), 'utf8');
    assert.doesNotMatch(localizedUi, /待真机|待真機|pending device test|开发者调试|開發者調試/);

    // NotificationCardFormatter uses formal copy (no raw "TUN" / "网络核心" jargon in connecting/disconnecting status)
    const connCard = NotificationCardFormatterMod.NotificationCardFormatter.format({
      state: ProbeModels.ConnectionState.CONNECTING,
      connectedDurationMs: 0,
      rxBytes: 0,
      txBytes: 0,
      rxRateBps: 0,
      txRateBps: 0
    });
    assert.equal(connCard.text, '正在建立安全 VPN 连接');
    assert.equal(connCard.text.includes('网络核心'), false);
    const discCard = NotificationCardFormatterMod.NotificationCardFormatter.format({
      state: ProbeModels.ConnectionState.DISCONNECTING,
      connectedDurationMs: 0,
      rxBytes: 0,
      txBytes: 0,
      rxRateBps: 0,
      txRateBps: 0
    });
    assert.equal(discCard.text, '正在断开连接并释放网络资源');
    assert.equal(discCard.text.includes('TUN'), false);
  });

  it('SystemProbeService.getInstalledVersionDisplay reads real bundleManager info and NEVER hardcodes 1.0.0 on failure', () => {
    let mockInfo = { versionName: '0.1.0-alpha.1', versionCode: 1000001 };
    let shouldThrow = false;
    const bundleManagerStub = {
      BundleFlag: { GET_BUNDLE_INFO_WITH_APPLICATION: 1 },
      getBundleInfoForSelfSync: () => {
        if (shouldThrow) throw new Error('IPC_DENIED');
        return mockInfo;
      }
    };
    const Extracted = extractMethods('services/SystemProbeService.ets', ['getInstalledVersionDisplay'], {
      bundleManager: bundleManagerStub
    });
    const inst = new Extracted();

    assert.equal(inst.getInstalledVersionDisplay(), '0.1.0-alpha.1 (1000001)');

    mockInfo = { versionName: '', versionCode: 1000001 };
    assert.equal(inst.getInstalledVersionDisplay(), 'Build 1000001');

    mockInfo = { versionName: '', versionCode: 0 };
    assert.equal(inst.getInstalledVersionDisplay(), '版本未获取');

    shouldThrow = true;
    const onErr = inst.getInstalledVersionDisplay();
    assert.equal(onErr, '版本未获取');
    assert.equal(onErr.includes('1.0.0'), false, 'MUST NEVER hardcode formal version 1.0.0 on read failure');

    // UI @State / @Prop defaults must also never hardcode 1.0.0
    const settingsSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SettingsTabView.ets'), 'utf8');
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    assert.equal(settingsSrc.includes("appVersionDisplay: string = '1.0.0'"), false);
    assert.equal(indexSrc.includes("appVersionDisplay: string = '1.0.0'"), false);
    assert.ok(settingsSrc.includes("appVersionDisplay: string = '版本未获取'"));
    assert.ok(indexSrc.includes("appVersionDisplay: string = '版本未获取'"));
  });

  it('SettingsTabView exposes Privacy/Permission viewer, exact third_party/licenses/ paths, no engineering page, verified test distribution bundleName & RC checklist', () => {
    const settingsSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SettingsTabView.ets'), 'utf8');
    assertLabel(settingsSrc, 'settingsPrivacyPolicyTitle', '隐私说明与权限用途', 'Text(this.t().settingsPrivacyPolicyTitle)');
    assertLabel(settingsSrc, 'settingsPermInternet', /ohos\.permission\.INTERNET\b/, 'Text(this.t().settingsPermInternet)');
    assertLabel(settingsSrc, 'settingsPermNetworkInfo', /ohos\.permission\.GET_NETWORK_INFO\b/, 'Text(this.t().settingsPermNetworkInfo)');
    assert.equal(settingsSrc.includes('LICENSES/'), false, 'Broken legacy LICENSES/ path must be removed');
    assert.ok(settingsSrc.includes('third_party/licenses/'));
    assert.ok(settingsSrc.includes('v2fly-domain-list-community-MIT.txt'));
    assert.ok(settingsSrc.includes('gaoyifan-china-operator-ip-MIT.txt'));
    assert.ok(settingsSrc.includes('https://github.com/SagerNet/sing-box/tree/v1.14.9'));
    assert.ok(settingsSrc.includes('https://github.com/star4277/ohos-go/tree/v1.26.5-beta1'));

    // Every referenced license/notice file actually exists in the repo
    for (const rel of [
      'LICENSE',
      'THIRD_PARTY_NOTICES.md',
      'third_party/sing-box-lock.json',
      'third_party/licenses/v2fly-domain-list-community-MIT.txt',
      'third_party/licenses/gaoyifan-china-operator-ip-MIT.txt',
      'docs/release-candidate-checklist.md'
    ]) {
      assert.equal(fs.existsSync(path.join(REPO_ROOT, rel)), true, `Referenced compliance file missing: ${rel}`);
    }

    const mainDir = path.dirname(ETS_ROOT);
    const routes = JSON.parse(fs.readFileSync(path.join(mainDir, 'resources/base/profile/main_pages.json'), 'utf8'));
    assert.ok(routes.src.includes('pages/Index'));
    assert.ok(!routes.src.includes('pages/ProbeDebugPage'));
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    const service = fs.readFileSync(path.join(ETS_ROOT, 'services', 'SystemProbeService.ets'), 'utf8');
    assert.doesNotMatch(settingsSrc + indexSrc + service, /isDebugBuild|onOpenDebugProbe|ProbeDebugPage/);
    assert.match(service, /getInstalledVersionDisplay/);
    assert.match(settingsSrc, /settingsExportDiagBtn/);
    assert.doesNotMatch(settingsSrc, /release-candidate-checklist\.md/);
    assert.match(settingsSrc, /Text\(this\.t\(\)\.settingsPrivacyDocLabel\)/);
    const strings = fs.readFileSync(path.join(ETS_ROOT, 'core', 'LocaleManager.ets'), 'utf8');
    assert.doesNotMatch(strings, /窗口已启用防截屏|視窗已啟用防截圖|task-switcher privacy protection enabled/);
    for (const [key, words] of [
      ['settingsPrivacyDocLabel', ['860332338@qq.com']],
      ['settingsPermInternet', ['DNS', 'www.gstatic.com']],
      ['settingsPermLocalStorage', ['14', '30']]
    ]) {
      const rows = strings.split('\n').filter(line => line.trim().startsWith(key + ": '"));
      assert.equal(rows.length, 3);
      for (const row of rows) for (const word of words) assert.ok(row.includes(word), key + ' missing ' + word);
    }

    // Validate this independent distribution build against its registered identity.
    const appJson = JSON.parse(fs.readFileSync(path.join(REPO_ROOT, 'app', 'AppScope', 'app.json5'), 'utf8'));
    assert.equal(appJson.app.bundleName, 'com.qiulei.linkflow');
    assert.equal(appJson.app.versionName, '1.0.0-beta.2');
    assert.equal(appJson.app.versionCode, 1000101);
    for (const name of ['common/VpnEventProtocol.ets', 'services/SystemProbeService.ets',
      'services/HarmonyAppVisibilityService.ets', 'vpn/LinkFlowVpnExtensionAbility.ets',
      'core/SplitPlainLanguagePresenter.ets']) {
      const code = fs.readFileSync(path.join(ETS_ROOT, name), 'utf8');
      assert.ok(code.includes(appJson.app.bundleName), name);
      assert.ok(!code.includes('com.linkflow.harmonyos.probe'), name);
    }
  });
});

describe('Pillar 4: ui_vpn_control.json Consistency, NO_VPN Stale Cleanup & Power/IO Guards', () => {
  it('syncControlStateConnected converges ui_vpn_control.json ONCE to CONNECTED, skips redundant writes, and refuses STOP/error/stale-gen overwrites', () => {
    const Extracted = extractMethods('services/SystemProbeService.ets', ['syncControlStateConnected'], {
      DesiredVpnAction: ProbeModels.DesiredVpnAction,
      Stage1ProbePhase: ProbeModels.Stage1ProbePhase,
      ExtensionLifecycleState: ProbeModels.ExtensionLifecycleState,
      ConnectionState: ProbeModels.ConnectionState
    });

    let saveCount = 0;
    let ui = {
      generation: 7,
      requestId: 'req_7',
      desiredAction: ProbeModels.DesiredVpnAction.START,
      phase: ProbeModels.Stage1ProbePhase.REQUESTING_AUTH,
      connectionStateMirror: ProbeModels.ConnectionState.CONNECTING,
      authorizationGranted: null,
      activeSplitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      stopConfirmedBySystem: false,
      lastErrorCode: 0,
      lastErrorMessage: '',
      updatedAtMs: 1000
    };
    let ext = {
      generation: 7,
      requestId: 'req_7',
      lifecycleState: ProbeModels.ExtensionLifecycleState.ACTIVE,
      phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
      connectionStateMirror: ProbeModels.ConnectionState.CONNECTED,
      extensionAlive: true,
      coreRunning: true,
      dataPlaneAttached: true,
      tunFd: 42,
      lastErrorCode: 0
    };

    const inst = new Extracted();
    inst.bridge = {
      loadUiControlState: () => ({ ...ui }),
      loadExtensionSnapshot: () => ({ ...ext }),
      saveUiControlState: (next) => {
        saveCount++;
        ui = { ...next };
        return true;
      }
    };

    // 1. Wrong gen or wrong requestId must NOT write
    assert.equal(inst.syncControlStateConnected(6, 'req_7', ProbeModels.SplitTunnelMode.ALLOW_LIST), false);
    assert.equal(inst.syncControlStateConnected(7, 'req_other', ProbeModels.SplitTunnelMode.ALLOW_LIST), false);
    assert.equal(saveCount, 0);

    // 2. First verified CONNECTED call syncs ui_vpn_control.json cleanly with 1 write
    assert.equal(inst.syncControlStateConnected(7, 'req_7', ProbeModels.SplitTunnelMode.ALLOW_LIST), true);
    assert.equal(saveCount, 1);
    assert.equal(ui.phase, ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE);
    assert.equal(ui.connectionStateMirror, ProbeModels.ConnectionState.CONNECTED);
    assert.equal(ui.authorizationGranted, true);
    assert.equal(ui.generation, 7);
    assert.equal(ui.requestId, 'req_7');

    // 3. Repeated calls while already converged perform ZERO additional disk writes
    assert.equal(inst.syncControlStateConnected(7, 'req_7', ProbeModels.SplitTunnelMode.ALLOW_LIST), false);
    assert.equal(inst.syncControlStateConnected(7, 'req_7', ProbeModels.SplitTunnelMode.ALLOW_LIST), false);
    assert.equal(saveCount, 1, 'Converged control file MUST NOT cause redundant disk writes');

    // 4. STOP or AUTH_DENIED or ERROR must NEVER be overwritten back to CONNECTED
    ui.desiredAction = ProbeModels.DesiredVpnAction.STOP;
    assert.equal(inst.syncControlStateConnected(7, 'req_7', ProbeModels.SplitTunnelMode.ALLOW_LIST), false);
    assert.equal(saveCount, 1);

    ui.desiredAction = ProbeModels.DesiredVpnAction.START;
    ui.phase = ProbeModels.Stage1ProbePhase.AUTH_DENIED;
    assert.equal(inst.syncControlStateConnected(7, 'req_7', ProbeModels.SplitTunnelMode.ALLOW_LIST), false);
    assert.equal(saveCount, 1);

    ui.phase = ProbeModels.Stage1ProbePhase.REQUESTING_AUTH;
    ext.coreRunning = false;
    assert.equal(inst.syncControlStateConnected(7, 'req_7', ProbeModels.SplitTunnelMode.ALLOW_LIST), false);
    assert.equal(saveCount, 1);
  });

  it('NO_VPN cold-start check clears stale CONNECTED ui_vpn_control.json even when extension snapshot is already IDLE', async () => {
    const Extracted = extractMethods('services/SystemProbeService.ets', ['refreshSnapshotWithSystemCheck'], {
      VpnStateReconciler,
      SystemVpnActiveCheck: ProbeModels.SystemVpnActiveCheck,
      ExtensionLifecycleState: ProbeModels.ExtensionLifecycleState,
      Stage1ProbePhase: ProbeModels.Stage1ProbePhase,
      ConnectionState: ProbeModels.ConnectionState,
      VpnDestroyResult: ProbeModels.VpnDestroyResult,
      DesiredVpnAction: ProbeModels.DesiredVpnAction,
      createDefaultExtensionSnapshot: ProbeModels.createDefaultExtensionSnapshot
    });

    let ui = {
      generation: 9,
      requestId: 'req_9',
      desiredAction: ProbeModels.DesiredVpnAction.START,
      phase: ProbeModels.Stage1ProbePhase.TUN_PROBE_ACTIVE,
      connectionStateMirror: ProbeModels.ConnectionState.CONNECTED,
      authorizationGranted: true,
      activeSplitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      stopConfirmedBySystem: false,
      lastErrorCode: 0,
      lastErrorMessage: '',
      updatedAtMs: Date.now() - 60000
    };
    let ext = ProbeModels.createDefaultExtensionSnapshot();
    ext.generation = 9;
    ext.lifecycleState = ProbeModels.ExtensionLifecycleState.IDLE;
    ext.phase = ProbeModels.Stage1ProbePhase.IDLE;
    ext.connectionStateMirror = ProbeModels.ConnectionState.DISCONNECTED;
    ext.extensionAlive = false;
    let configCleared = 0;

    const inst = new Extracted();
    inst.lastOsVpnCheck = ProbeModels.SystemVpnActiveCheck.UNAVAILABLE;
    inst.lastOsVpnCheckGen = 0;
    inst.inFlightOsCheckPromise = null;
    inst.inFlightOsCheckKey = '';
    inst.bridge = {
      loadUiControlState: () => ({ ...ui }),
      loadExtensionSnapshot: () => ({ ...ext }),
      saveExtensionSnapshot: (next) => { ext = { ...next }; return true; },
      saveUiControlState: (next) => { ui = { ...next }; return true; },
      clearRuntimeSingBoxConfig: () => { configCleared++; }
    };
    inst.checkSystemVpnActive = async () => ProbeModels.SystemVpnActiveCheck.NO_VPN;
    inst.readSnapshot = () => ({ phase: ext.phase, ui, ext });

    await inst.refreshSnapshotWithSystemCheck();
    assert.equal(ui.desiredAction, ProbeModels.DesiredVpnAction.NONE, 'Stale CONNECTED ui_vpn_control.json must reset on NO_VPN');
    assert.equal(ui.phase, ProbeModels.Stage1ProbePhase.IDLE);
    assert.equal(ui.connectionStateMirror, ProbeModels.ConnectionState.DISCONNECTED);
    assert.equal(ext.destroyResult, ProbeModels.VpnDestroyResult.NONE, 'Must NOT fabricate VpnDestroyResult.SUCCEEDED');
    assert.equal(configCleared, 1);
  });

  it('Index.ets pauses timers on hide/background, coalesces OS checks & skips idle 157-preset allocation; acceptance plan covers 2h/8h unplugged protocol', () => {
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    assert.ok(indexSrc.includes('hasBackgroundedSinceDiscovery'), 'Index must track genuine background returns for discovery cooldown');
    assert.ok(indexSrc.includes('lastOsCheckCompletedAtMs'), 'Index must coalesce back-to-back automatic OS VPN checks');
    assert.ok(indexSrc.includes('lastPresetSyncKey'), 'Index must avoid rebuilding 157-preset arrays on every idle timer tick');
    assert.ok(indexSrc.includes('this.stopForegroundDisplayTimer();'), 'Index must stop UI polling timer on hide/background');

    const ctrlSrc = fs.readFileSync(path.join(ETS_ROOT, 'core', 'ConnectionController.ets'), 'utf8');
    assert.ok(ctrlSrc.includes('syncControlStateConnected('), 'ConnectionController must sync control file upon verified CONNECTED');
    // Verify 2581f27 DevEco 26 strict ArkTS fixes are strictly preserved
    assert.ok(ctrlSrc.includes('?? SystemVpnActiveCheck.UNAVAILABLE'), 'Must preserve 2581f27 UNAVAILABLE fallback');
    assert.ok(ctrlSrc.includes('snap.reason'), 'Must preserve 2581f27 snap.reason fix');

    const planDoc = fs.readFileSync(path.join(REPO_ROOT, 'docs', 'container-host-acceptance-plan.md'), 'utf8');
    for (const token of ['系统撤权', '快速重连', '唤醒后', '2 小时', '8 小时', '仅采拔线数据']) {
      assert.ok(planDoc.includes(token), `Acceptance plan must cover: ${token}`);
    }
  });
});
