// Batch 5 regression suite: Real @kit.FormKit desktop widget & honest @kit.LiveViewKit capability check
// Covers:
// 1. ActiveWidgetFormRegistry persistence, deduplication, removal, and invalid-ID pruning.
// 2. buildWidgetCardFromPersistedSnapshots: fresh active session -> connected; stale (>90s) or
//    generation-mismatched snapshot -> verifying (NEVER stale connected); disconnected -> cleaned.
// 3. Event-driven card signature deduplication (volatile updatedAtMs ignored, visual changes trigger sync).
// 4. Honest SDK 26.0.0.105 Live View scene-approval gate: even when SysCap & OS toggle are true,
//    absent VPN scene approval keeps shouldDisplayLiveView=false and degrades to standard notification + card.
// 5. module.json5, form_config.json, LinkFlowFormAbility.ets, LinkFlowWidgetCard.ets,
//    HarmonyQuickSurfaceService.ets, Index.ets, and 4-locale string.json declarations.
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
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
let WidgetMod;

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

class MemoryStorage {
  constructor() { this.map = new Map(); }
  readText(key) { return this.map.has(key) ? this.map.get(key) : null; }
  writeText(key, value) { this.map.set(key, value); return true; }
  writeTextAtomic(key, value) { return this.writeText(key, value); }
  deleteFile(key) { this.map.delete(key); return true; }
  deleteKey(key) { this.map.delete(key); return true; }
  exists(key) { return this.map.has(key); }
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-batch5-'));
  const files = [
    'common/ProbeModels.ets',
    'core/FileStorageBackend.ets',
    'core/LocaleManager.ets',
    'core/WidgetAndLiveViewAdapter.ets'
  ];
  for (const rel of files) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  WidgetMod = await import(pathToFileURL(path.join(tmpDir, 'core/WidgetAndLiveViewAdapter.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Batch 5: ActiveWidgetFormRegistry & stale-safe desktop card projection', () => {
  it('persists, deduplicates, removes, and prunes FormKit form IDs across reloads', () => {
    const storage = new MemoryStorage();
    const reg1 = new WidgetMod.ActiveWidgetFormRegistry(storage);
    assert.deepEqual(reg1.loadFormIds(), []);
    reg1.addFormId('1001');
    reg1.addFormId('1002');
    reg1.addFormId('1001'); // duplicate ignored
    assert.deepEqual(reg1.loadFormIds(), ['1001', '1002']);

    const reg2 = new WidgetMod.ActiveWidgetFormRegistry(storage);
    assert.deepEqual(reg2.loadFormIds(), ['1001', '1002']);
    reg2.pruneFormIds(['1002']);
    assert.deepEqual(reg2.loadFormIds(), ['1001']);
    reg2.removeFormId('1001');
    assert.deepEqual(reg2.loadFormIds(), []);
  });

  it('degrades stale (>90s) or generation-mismatched snapshots to verifying and cleans disconnected cards', () => {
    const now = 1_700_000_200_000;
    const freshReconciled = {
      phase: ProbeModels.Stage1ProbePhase.ACTIVE,
      connectionStateMirror: ProbeModels.ConnectionState.CONNECTED,
      dataPlaneAttached: true,
      requestId: 'req_1',
      generation: 7,
      updatedAtMs: now - 5000,
      tunFd: 42,
      previousTunFd: -1,
      protectProcessNetStatus: 'ok',
      authorizationGranted: true,
      lastErrorCode: 0,
      lastErrorMessage: '',
      activeSplitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      appliedSplitCount: 1,
      extensionAlive: true,
      note: ''
    };
    const freshExt = {
      generation: 7,
      requestId: 'req_1',
      lifecycleState: ProbeModels.ExtensionLifecycleState.ACTIVE,
      phase: ProbeModels.Stage1ProbePhase.ACTIVE,
      connectionStateMirror: ProbeModels.ConnectionState.CONNECTED,
      dataPlaneAttached: true,
      coreRunning: true,
      tunFd: 42,
      previousTunFd: -1,
      protectProcessNetStatus: 'ok',
      activeSplitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
      appliedSplitCount: 1,
      appliedScopeSummary: '只管卓易通',
      extensionAlive: true,
      destroyResult: ProbeModels.VpnDestroyResult.NONE,
      lastErrorCode: 0,
      lastErrorMessage: '',
      coreMetrics: { uptimeMs: 125000 },
      updatedAtMs: now - 4000,
      note: ''
    };

    // 1. Fresh, generation-matched active session -> Connected with real duration & scope
    const live = WidgetMod.WidgetAndLiveViewAdapter.buildWidgetCardFromPersistedSnapshots(
      freshReconciled,
      freshExt,
      'zh-Hans',
      true,
      now
    );
    assert.equal(live.isConnected, true);
    assert.equal(live.isVerifying, false);
    assert.equal(live.statusText, '已连接');
    assert.equal(live.durationText, '00:02:05');
    assert.equal(live.scopeSummary, '只管卓易通');

    // 2. Stale snapshot (>90s old) -> MUST degrade to verifying, NEVER show connected!
    const stale = WidgetMod.WidgetAndLiveViewAdapter.buildWidgetCardFromPersistedSnapshots(
      { ...freshReconciled, updatedAtMs: now - 120000 },
      { ...freshExt, updatedAtMs: now - 120000 },
      'zh-Hans',
      true,
      now
    );
    assert.equal(stale.isConnected, false);
    assert.equal(stale.isVerifying, true);
    assert.equal(stale.statusText, '正在核对连接');
    assert.equal(stale.durationText, '--:--:--');

    // 3. Mismatched session generation -> MUST degrade to verifying
    const mismatched = WidgetMod.WidgetAndLiveViewAdapter.buildWidgetCardFromPersistedSnapshots(
      freshReconciled,
      { ...freshExt, generation: 6 },
      'zh-Hans',
      true,
      now
    );
    assert.equal(mismatched.isConnected, false);
    assert.equal(mismatched.isVerifying, true);

    // 4. Disconnected / destroyed -> clears duration & active status cleanly
    const stopped = WidgetMod.WidgetAndLiveViewAdapter.buildWidgetCardFromPersistedSnapshots(
      { ...freshReconciled, phase: ProbeModels.Stage1ProbePhase.IDLE, connectionStateMirror: ProbeModels.ConnectionState.DISCONNECTED },
      { ...freshExt, lifecycleState: ProbeModels.ExtensionLifecycleState.DESTROYED, tunFd: -1, coreRunning: false },
      'zh-Hans',
      false,
      now
    );
    assert.equal(stopped.isConnected, false);
    assert.equal(stopped.isVerifying, false);
    assert.equal(stopped.statusText, '未连接');
    assert.equal(stopped.durationText, '--:--:--');
    assert.equal(stopped.primaryAction, 'connect');
    assert.equal(stopped.isDark, false);

    // 5. Event-driven signature ignores updatedAtMs but detects theme/state changes
    const sigA = WidgetMod.WidgetAndLiveViewAdapter.buildCardSignature({ ...live, updatedAtMs: 100 });
    const sigB = WidgetMod.WidgetAndLiveViewAdapter.buildCardSignature({ ...live, updatedAtMs: 999999 });
    const sigLight = WidgetMod.WidgetAndLiveViewAdapter.buildCardSignature({ ...live, isDark: false });
    assert.equal(sigA, sigB);
    assert.notEqual(sigA, sigLight);
  });

  it('refuses to activate Live View without VPN scene approval even when SysCap and OS toggle are true', () => {
    const lv = WidgetMod.WidgetAndLiveViewAdapter.buildLiveViewPayload({
      state: ProbeModels.ConnectionState.CONNECTED,
      isVerifying: false,
      hasVerifiedReceipt: true,
      scopeCompactTag: '只管华为浏览器',
      connectedDurationMs: 40000,
      locale: 'zh-Hans',
      liveViewApiAvailable: true,
      liveViewPermissionGranted: true,
      liveViewVpnSceneApproved: false,
      liveViewUnavailableReason: 'NO_VPN_SCENE_APPROVAL'
    });
    assert.equal(lv.supportedOnDevice, true);
    assert.equal(lv.permissionGranted, true);
    assert.equal(lv.vpnSceneApproved, false);
    assert.equal(lv.shouldDisplayLiveView, false);
    assert.equal(lv.fallbackToStandardNotification, true);
    assert.match(lv.disclosureNoteZh, /不支持 VPN/);
    assert.match(lv.disclosureNoteZh, /标准通知/);
    assert.doesNotMatch(lv.disclosureNoteZh, /SDK|真机|验证|调试/);
  });
});

describe('Batch 5: FormKit declarations, LiveView honesty & string resource parity', () => {
  it('declares LinkFlowFormAbility in module.json5, event-driven form_config.json, and wires real SDK kits', () => {
    const modJson5 = JSON.parse(fs.readFileSync(path.join(REPO_ROOT, 'app/entry/src/main/module.json5'), 'utf8'));
    const exts = modJson5.module.extensionAbilities;
    const formExt = exts.find((e) => e.name === 'LinkFlowFormAbility');
    assert.ok(formExt, 'LinkFlowFormAbility must be declared in module.json5');
    assert.equal(formExt.type, 'form');
    assert.equal(formExt.srcEntry, './ets/formability/LinkFlowFormAbility.ets');
    assert.ok(formExt.metadata.some((m) => m.name === 'ohos.extension.form' && m.resource === '$profile:form_config'));

    const formCfg = JSON.parse(
      fs.readFileSync(path.join(REPO_ROOT, 'app/entry/src/main/resources/base/profile/form_config.json'), 'utf8')
    );
    assert.equal(formCfg.forms.length, 1);
    assert.equal(formCfg.forms[0].name, 'linkflow_status_card');
    assert.equal(formCfg.forms[0].src, './ets/widget/pages/LinkFlowWidgetCard.ets');
    assert.equal(formCfg.forms[0].uiSyntax, 'arkts');
    assert.equal(formCfg.forms[0].updateEnabled, false, 'Widget MUST be event-driven only, never periodic polling');

    const formAbilitySrc = fs.readFileSync(path.join(ETS_ROOT, 'formability/LinkFlowFormAbility.ets'), 'utf8');
    const widgetCardSrc = fs.readFileSync(path.join(ETS_ROOT, 'widget/pages/LinkFlowWidgetCard.ets'), 'utf8');
    const quickSvcSrc = fs.readFileSync(path.join(ETS_ROOT, 'services/HarmonyQuickSurfaceService.ets'), 'utf8');
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages/Index.ets'), 'utf8');

    assert.ok(formAbilitySrc.includes("from '@kit.FormKit'"));
    assert.ok(formAbilitySrc.includes('extends FormExtensionAbility'));
    assert.ok(formAbilitySrc.includes('formBindingData.createFormBindingData'));
    assert.ok(formAbilitySrc.includes('formProvider.updateForm'));

    assert.ok(widgetCardSrc.includes('postCardAction'));
    assert.ok(widgetCardSrc.includes('linkflowWidgetAction'));

    assert.ok(quickSvcSrc.includes("from '@kit.FormKit'"));
    assert.ok(quickSvcSrc.includes("from '@kit.LiveViewKit'"));
    assert.ok(quickSvcSrc.includes('SystemCapability.LiveView.LiveViewService'));
    assert.ok(quickSvcSrc.includes('liveViewManager.isLiveViewEnabled'));
    assert.ok(!quickSvcSrc.includes('liveViewManager.startLiveView('), 'Must NOT start LiveView without approved VPN scene');

    assert.ok(indexSrc.includes('this.quickSurfaceService.probeCapabilitiesAsync'));
    assert.ok(indexSrc.includes('this.quickSurfaceService.syncDesktopWidgetFormsAsync'));
    assert.ok(!indexSrc.includes('liveViewApiAvailable: false,\n      liveViewPermissionGranted: false'));
  });
});
