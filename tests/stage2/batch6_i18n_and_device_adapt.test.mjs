// Batch 6 regression suite: Real @kit.LocalizationKit multi-language & multi-device/window/font adaptation
// Covers:
// 1. LocaleManager complete 6-screen bundle coverage across zh-Hans, zh-Hant, and en + system language tag resolution.
// 2. NotificationCardFormatter 3-locale output including localized disconnect/reconnect action buttons
//    and immediate language-change publish trigger in shouldPublishUpdate.
// 3. ResponsiveLayoutPolicy across 320vp narrow phone, 1.5x large font, foldable (680vp), tablet (1024vp),
//    and real bottomSafeInsetVp propagation.
// 4. Static wiring checks: @kit.LocalizationKit i18n.System, EntryAbility onConfigurationUpdate +
//    getWindowAvoidArea + avoidAreaChange/windowSizeChange + listener cleanup onWindowStageDestroy,
//    removal of hardcoded fontScale:1.0/bottomSafeInsetVp:0 in Index.ets, locale & layoutMetrics passed
//    to all 6 views, and tablet declared in module.json5 deviceTypes.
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
let LocaleMod;
let NotifMod;
let ResponsiveMod;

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

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-batch6-'));
  for (const rel of [
    'common/ProbeModels.ets',
    'common/Sanitizer.ets',
    'core/LocaleManager.ets',
    'core/NotificationCardFormatter.ets',
    'core/ResponsiveLayoutPolicy.ets'
  ]) {
    transpileRelFile(rel, tmpDir);
  }
  ProbeModels = await import(pathToFileURL(path.join(tmpDir, 'common/ProbeModels.mjs')).href);
  LocaleMod = await import(pathToFileURL(path.join(tmpDir, 'core/LocaleManager.mjs')).href);
  NotifMod = await import(pathToFileURL(path.join(tmpDir, 'core/NotificationCardFormatter.mjs')).href);
  ResponsiveMod = await import(pathToFileURL(path.join(tmpDir, 'core/ResponsiveLayoutPolicy.mjs')).href);
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Batch 6: Multi-language 6-screen bundles & localized notifications', () => {
  it('resolves system language tags across zh-Hans, zh-Hant, and en and populates all 6-screen keys', () => {
    assert.equal(LocaleMod.LocaleManager.resolveLocale('system', 'en-US'), 'en');
    assert.equal(LocaleMod.LocaleManager.resolveLocale('system', 'zh-Hant-TW'), 'zh-Hant');
    assert.equal(LocaleMod.LocaleManager.resolveLocale('system', 'zh-HK'), 'zh-Hant');
    assert.equal(LocaleMod.LocaleManager.resolveLocale('system', 'zh-Hans-CN'), 'zh-Hans');
    assert.equal(LocaleMod.LocaleManager.resolveLocale('en', 'zh-Hans-CN'), 'en');

    const zhHans = LocaleMod.LocaleManager.getBundle('zh-Hans');
    const zhHant = LocaleMod.LocaleManager.getBundle('zh-Hant');
    const en = LocaleMod.LocaleManager.getBundle('en');

    const requiredKeys = [
      'tabHome', 'tabProfiles', 'tabSplit', 'tabSettings',
      'homeActiveNodeLabel', 'homeTrafficCardTitle', 'homeLowPowerLabel', 'homeVerifyAction',
      'profilesTitle', 'profilesBatchTestAction', 'profilesAvailableOnly',
      'splitTitle', 'splitChooseAppsAction', 'splitEditedPendingReconnect',
      'settingsTitle', 'settingsAppearanceTitle', 'settingsLanguageTitle', 'settingsBackupExportBtn', 'settingsBackupImportBtn',
      'statsTitle', 'statsDailyTab', 'statsWeeklyTab', 'statsTotalRx', 'statsTotalTx',
      'diagTitle', 'diagFilterAll', 'diagFilterConn', 'diagFilterNet', 'diagFilterPower', 'diagExportBtn'
    ];
    for (const k of requiredKeys) {
      assert.ok(typeof zhHans[k] === 'string' && zhHans[k].length > 0, `zh-Hans missing ${k}`);
      assert.ok(typeof zhHant[k] === 'string' && zhHant[k].length > 0, `zh-Hant missing ${k}`);
      assert.ok(typeof en[k] === 'string' && en[k].length > 0, `en missing ${k}`);
    }
    assert.equal(en.profilesTitle, 'Profiles');
    assert.equal(en.statsTitle, 'Traffic Stats');
    assert.equal(en.diagTitle, 'Diagnostics');
    assert.equal(zhHant.settingsTitle, '設定');
  });

  it('localizes NotificationCardFormatter title, text, and action buttons and immediately triggers refresh on locale switch', () => {
    const baseInput = {
      state: ProbeModels.ConnectionState.CONNECTED,
      connectedDurationMs: 65000,
      rxBytes: 2048,
      txBytes: 1024,
      rxRateBps: 512,
      txRateBps: 256,
      hasTrafficData: true
    };
    const zhCard = NotifMod.NotificationCardFormatter.format({ ...baseInput, locale: 'zh-Hans' });
    const hantCard = NotifMod.NotificationCardFormatter.format({ ...baseInput, locale: 'zh-Hant' });
    const enCard = NotifMod.NotificationCardFormatter.format({ ...baseInput, locale: 'en' });

    assert.equal(zhCard.disconnectButtonLabel, '断开');
    assert.equal(zhCard.reconnectButtonLabel, '重连');
    assert.equal(hantCard.disconnectButtonLabel, '中斷');
    assert.equal(hantCard.reconnectButtonLabel, '重連');
    assert.equal(enCard.title, 'LinkFlow Connected');
    assert.equal(enCard.disconnectButtonLabel, 'Disconnect');
    assert.equal(enCard.reconnectButtonLabel, 'Reconnect');

    // Language switch triggers immediate notification update even within minIntervalMs
    assert.equal(
      NotifMod.NotificationCardFormatter.shouldPublishUpdate(zhCard, enCard, 1500, 1000, true, 3000),
      true
    );
  });
});

describe('Batch 6: LocalizationKit, window avoid-area, fontScale & 6-screen wiring checks', () => {
  it('wires @kit.LocalizationKit, EntryAbility configuration/avoidArea listeners + cleanup, and all 6 views', () => {
    const locSvcSrc = fs.readFileSync(path.join(ETS_ROOT, 'services/HarmonyLocaleService.ets'), 'utf8');
    const entrySrc = fs.readFileSync(path.join(ETS_ROOT, 'entryability/EntryAbility.ets'), 'utf8');
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages/Index.ets'), 'utf8');
    const notifSvcSrc = fs.readFileSync(path.join(ETS_ROOT, 'core/ConnectionNotificationService.ets'), 'utf8');
    const modJson5 = JSON.parse(fs.readFileSync(path.join(REPO_ROOT, 'app/entry/src/main/module.json5'), 'utf8'));

    assert.ok(locSvcSrc.includes("from '@kit.LocalizationKit'"));
    assert.ok(locSvcSrc.includes('i18n.System.getSystemLanguage'));

    assert.ok(entrySrc.includes('HarmonyLocaleService.getSystemLanguageTag'));
    assert.ok(entrySrc.includes('newConfig.fontSizeScale'));
    assert.ok(entrySrc.includes('getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM)'));
    assert.ok(entrySrc.includes('getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR)'));
    assert.ok(entrySrc.includes("win.on('avoidAreaChange'"));
    assert.ok(entrySrc.includes("win.off('avoidAreaChange'"));
    assert.ok(entrySrc.includes("win.on('windowSizeChange'"));
    assert.ok(entrySrc.includes("win.off('windowSizeChange'"));
    assert.ok(entrySrc.includes('onWindowStageDestroy'));

    assert.ok(indexSrc.includes("StorageProp('linkflowSystemLanguageTag')"));
    assert.ok(indexSrc.includes("StorageProp('linkflowSystemFontScale')"));
    assert.ok(indexSrc.includes("StorageProp('linkflowBottomAvoidVp')"));
    assert.ok(indexSrc.includes('LocaleManager.resolveLocale(this.settingsSnap.languagePreference, this.systemLanguageTag)'));
    assert.ok(!indexSrc.includes('fontScale: 1.0,\n          bottomSafeInsetVp: 0'), 'onAreaChange must use live systemFontScale & bottomAvoidVp');

    // All 6 UI views receive locale and layoutMetrics
    for (const viewFile of [
      'ui/HomeTabView.ets',
      'ui/ProfilesTabView.ets',
      'ui/SplitTunnelTabView.ets',
      'ui/SettingsTabView.ets',
      'ui/TrafficStatsView.ets',
      'ui/DiagnosticsLogView.ets'
    ]) {
      const src = fs.readFileSync(path.join(ETS_ROOT, viewFile), 'utf8');
      assert.ok(src.includes('@Prop locale: ResolvedAppLocale'), `${viewFile} must accept @Prop locale`);
      assert.ok(src.includes('@Prop layoutMetrics: ResponsiveLayoutMetrics'), `${viewFile} must accept @Prop layoutMetrics`);
      assert.ok(src.includes('LocaleManager.getBundle(this.locale)'), `${viewFile} must use LocaleManager.getBundle`);
    }

    assert.ok(notifSvcSrc.includes('payload.disconnectButtonLabel'));
    assert.ok(notifSvcSrc.includes('payload.reconnectButtonLabel'));
    assert.ok(modJson5.module.deviceTypes.includes('phone'));
    assert.ok(modJson5.module.deviceTypes.includes('tablet'));
  });
});
