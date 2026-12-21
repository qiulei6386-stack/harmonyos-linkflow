import test, { describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { assertLabel } from './localized_ui_assert.mjs';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { stripTypeScriptTypes } from 'node:module';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ENTRY_MAIN = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main');
const ETS_ROOT = path.join(ENTRY_MAIN, 'ets');
const MEDIA_DIR = path.join(ENTRY_MAIN, 'resources', 'base', 'media');

let tmpDir = '';
let ProbeModelsMod;
let FileStorageBackendMod;
let SecureCredentialVaultMod;
let AppSettingsStoreMod;
let ThemeTokensMod;
let ProfileImportParserMod;
let ProfileStoreMod;
let TelemetryMetricsMod;
let ConnectionDiagnosticsMod;

function transpileRelFile(relPath, outRoot) {
  const srcPath = path.join(ETS_ROOT, relPath);
  const raw = fs.readFileSync(srcPath, 'utf8');
  let jsCode = stripTypeScriptTypes(raw, { mode: 'transform' });
  jsCode = jsCode.replace(/(from\s+['"])(\.[^'"]+)(['"])/g, (_m, p1, spec, p3) => {
    if (spec.endsWith('.mjs') || spec.endsWith('.js')) {
      return `${p1}${spec}${p3}`;
    }
    return `${p1}${spec}.mjs${p3}`;
  });
  const outPath = path.join(outRoot, relPath.replace(/\.ets$/, '.mjs'));
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, jsCode, 'utf8');
  return outPath;
}

function hexToRgb(hex) {
  const clean = hex.replace(/^#/, '');
  const rgbHex = clean.length === 8 ? clean.slice(2) : clean;
  return [
    parseInt(rgbHex.slice(0, 2), 16),
    parseInt(rgbHex.slice(2, 4), 16),
    parseInt(rgbHex.slice(4, 6), 16)
  ];
}

function relativeLuminance(hex) {
  const [r, g, b] = hexToRgb(hex).map((v) => {
    const s = v / 255;
    return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

function contrastRatio(hexA, hexB) {
  const la = relativeLuminance(hexA);
  const lb = relativeLuminance(hexB);
  const hi = Math.max(la, lb);
  const lo = Math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-ux-theme-import-timer-'));
  const probePath = transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  transpileRelFile('common/VpnConfigRules.ets', tmpDir);
  transpileRelFile('common/SplitScopeFingerprint.ets', tmpDir);
  transpileRelFile('common/EventLogBuffer.ets', tmpDir);
  transpileRelFile('common/SystemDiagnosticsParser.ets', tmpDir);
  transpileRelFile('core/SmartRoutingRules.ets', tmpDir);
  transpileRelFile('core/MiniBoxRoutingCompiler.ets', tmpDir);
  transpileRelFile('core/ProfileConfigManager.ets', tmpDir);

  const storagePath = transpileRelFile('core/FileStorageBackend.ets', tmpDir);
  const vaultPath = transpileRelFile('core/SecureCredentialVault.ets', tmpDir);
  transpileRelFile('core/LocaleManager.ets', tmpDir);
  const settingsPath = transpileRelFile('core/AppSettingsStore.ets', tmpDir);
  const themePath = transpileRelFile('ui/ThemeTokens.ets', tmpDir);
  transpileRelFile('core/AirportSubscriptionParser.ets', tmpDir);
  const parserPath = transpileRelFile('core/ProfileImportParser.ets', tmpDir);
  const storePath = transpileRelFile('core/ProfileStore.ets', tmpDir);
  const telPath = transpileRelFile('core/TelemetryMetrics.ets', tmpDir);
  const diagPath = transpileRelFile('core/ConnectionDiagnostics.ets', tmpDir);

  ProbeModelsMod = await import(pathToFileURL(probePath).href);
  FileStorageBackendMod = await import(pathToFileURL(storagePath).href);
  SecureCredentialVaultMod = await import(pathToFileURL(vaultPath).href);
  AppSettingsStoreMod = await import(pathToFileURL(settingsPath).href);
  ThemeTokensMod = await import(pathToFileURL(themePath).href);
  ProfileImportParserMod = await import(pathToFileURL(parserPath).href);
  ProfileStoreMod = await import(pathToFileURL(storePath).href);
  TelemetryMetricsMod = await import(pathToFileURL(telPath).href);
  ConnectionDiagnosticsMod = await import(pathToFileURL(diagPath).href);
});

after(() => {
  if (tmpDir) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Feedback ①: Bottom White Strip Safe-Area, Uniform Vector Icons, and Neutral Placeholders', () => {
  test('1. All 10 bundled local SVG vector icons exist, use uniform 24x24 viewBox, and every $r(app.media.*) in ETS resolves cleanly', () => {
    const requiredSvgs = [
      'ic_tab_home.svg',
      'ic_tab_profiles.svg',
      'ic_tab_split.svg',
      'ic_tab_settings.svg',
      'ic_power_core.svg',
      'ic_arrow_back.svg',
      'ic_more_vert.svg',
      'ic_arrow_down.svg',
      'ic_arrow_up.svg',
      'ic_chevron_right.svg'
    ];
    for (const svgFile of requiredSvgs) {
      const fp = path.join(MEDIA_DIR, svgFile);
      assert.ok(fs.existsSync(fp), `Missing bundled local vector SVG: ${svgFile}`);
      const content = fs.readFileSync(fp, 'utf8');
      assert.ok(content.includes('<svg') && content.includes('viewBox="0 0 24 24"'), `${svgFile} must use uniform 24x24 viewBox`);
      assert.ok(content.includes('fill="#000000"'), `${svgFile} must use monochrome fill for ArkUI .fillColor tinting`);
      assert.ok(!content.includes('xlink:href') && !content.includes('<image'), `${svgFile} must be pure local vector geometry`);
    }

    // Audit every $r('app.media.<name>') across all .ets files
    const availableStems = new Set(fs.readdirSync(MEDIA_DIR).map((f) => path.parse(f).name));
    const missingRefs = [];
    const walk = (dir) => {
      for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
        const full = path.join(dir, entry.name);
        if (entry.isDirectory()) {
          walk(full);
        } else if (entry.name.endsWith('.ets')) {
          const src = fs.readFileSync(full, 'utf8');
          for (const m of src.matchAll(/\$r\('app\.media\.([a-zA-Z0-9_]+)'\)/g)) {
            if (!availableStems.has(m[1])) {
              missingRefs.push(`${full}: ${m[1]}`);
            }
          }
        }
      }
    };
    walk(ETS_ROOT);
    assert.deepEqual(missingRefs, [], `Broken media references found: ${missingRefs.join(', ')}`);
  });

  test('2. Index.ets removes legacy emoji/Unicode tab glyphs, expands bottom bar bgCard into SafeAreaEdge.BOTTOM without hiding gestures, and EntryAbility syncs window/keyboard', () => {
    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    const entrySrc = fs.readFileSync(path.join(ETS_ROOT, 'entryability', 'EntryAbility.ets'), 'utf8');

    for (const badGlyph of ["'⌂'", "'☰'", "'⇄'", "'⚙'"]) {
      assert.ok(!indexSrc.includes(badGlyph), `Index.ets must not use misaligned glyph/emoji ${badGlyph}`);
    }
    for (const tabSvg of ['ic_tab_home', 'ic_tab_profiles', 'ic_tab_split', 'ic_tab_settings']) {
      assert.ok(indexSrc.includes(`$r('app.media.${tabSvg}')`), `Index.ets must use local SVG ${tabSvg}`);
    }
    assert.ok(
      indexSrc.includes('.expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])'),
      'Bottom tab bar wrapper must expand bgCard behind the bottom gesture indicator'
    );
    assert.ok(
      indexSrc.includes('.expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])'),
      'Root container must expand bgCanvas into top status bar and bottom gesture safe areas'
    );
    assert.ok(!indexSrc.includes('setWindowSystemBarEnable([])'), 'Must never hide system navigation/gesture bar');

    assert.ok(entrySrc.includes('setWindowBackgroundColor('), 'EntryAbility must paint native window background');
    assert.ok(entrySrc.includes('setWindowSystemBarProperties('), 'EntryAbility must sync status & navigation bar properties');
    assert.ok(entrySrc.includes('isNavigationBarLightIcon'), 'EntryAbility must adapt navigation gesture bar icon luminance');
    assert.ok(entrySrc.includes('onConfigurationUpdate('), 'EntryAbility must react to system dark/light configuration updates');
    assert.ok(entrySrc.includes('KeyboardAvoidMode.RESIZE'), 'EntryAbility must set keyboard resize avoidance');

    const baseColor = JSON.parse(fs.readFileSync(path.join(ENTRY_MAIN, 'resources', 'base', 'element', 'color.json'), 'utf8'));
    const darkColor = JSON.parse(fs.readFileSync(path.join(ENTRY_MAIN, 'resources', 'dark', 'element', 'color.json'), 'utf8'));
    assert.equal(baseColor.color[0].value, '#F4F7FB');
    assert.equal(darkColor.color[0].value, '#0B1018');
  });
});

describe('Feedback ②: Complete White Light Theme (Follow System / Light / Dark) Across All 6 Screens', () => {
  test('3. AppSettingsStore supports system/light/dark persistence, legacy migration, and effective theme resolution', () => {
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { AppSettingsStore } = AppSettingsStoreMod;

    // Fresh install defaults to 'system'
    const storage = new InMemoryStorageBackend();
    const store = new AppSettingsStore(storage);
    assert.equal(store.getSnapshot().themePreference, 'system');
    assert.equal(AppSettingsStore.resolveEffectiveTheme('system', true), 'dark');
    assert.equal(AppSettingsStore.resolveEffectiveTheme('system', false), 'light');

    // Explicit light persists across cold restart and overrides dark system
    store.setThemePreference('light');
    const reloadedLight = new AppSettingsStore(storage);
    assert.equal(reloadedLight.getSnapshot().themePreference, 'light');
    assert.equal(AppSettingsStore.resolveEffectiveTheme(reloadedLight.getSnapshot().themePreference, true), 'light');

    // Explicit dark persists and overrides light system
    reloadedLight.setThemePreference('dark');
    const reloadedDark = new AppSettingsStore(storage);
    assert.equal(reloadedDark.getSnapshot().themePreference, 'dark');
    assert.equal(AppSettingsStore.resolveEffectiveTheme(reloadedDark.getSnapshot().themePreference, false), 'dark');

    // Legacy v1 JSON (only themeMode: 'light', no themePreference) migrates cleanly to 'light'
    const legacyStorage = new InMemoryStorageBackend();
    legacyStorage.writeTextAtomic('linkflow_settings_v1.json', JSON.stringify({
      schemaVersion: 1,
      allowBackgroundRun: true,
      lowPowerModeEnabled: true,
      autoReconnectOnNetworkSwitch: true,
      allowFreeOsMemoryOnDrop: true,
      mtu: 1400,
      themeMode: 'light',
      updatedAtMs: 12345
    }));
    const migrated = new AppSettingsStore(legacyStorage);
    assert.equal(migrated.getSnapshot().themePreference, 'light');
    assert.equal(migrated.getSnapshot().themeMode, 'light');
  });

  test('4. Light & Dark palettes meet readability contrast thresholds and ALL 6 UI screens + Index.ets use dynamic palette with ZERO dark-only leftovers', () => {
    const { ThemeColors } = ThemeTokensMod;
    const light = ThemeColors.getPalette('light');
    const dark = ThemeColors.getPalette('dark');

    // WCAG AA readability checks (>= 4.5:1) in BOTH white light and dark graphite themes
    assert.ok(contrastRatio(light.textPrimary, light.bgCanvas) >= 12.0, 'Light textPrimary vs bgCanvas contrast');
    assert.ok(contrastRatio(light.textPrimary, light.bgCard) >= 14.0, 'Light textPrimary vs bgCard contrast');
    assert.ok(contrastRatio(light.textMuted, light.bgCard) >= 6.5, 'Light textMuted vs bgCard contrast');
    assert.ok(contrastRatio(light.textOnAccent, light.buttonBlue) >= 4.5, 'Light textOnAccent vs buttonBlue contrast');
    assert.ok(contrastRatio(dark.textPrimary, dark.bgCanvas) >= 14.0, 'Dark textPrimary vs bgCanvas contrast');
    assert.ok(contrastRatio(dark.textMuted, dark.bgCard) >= 5.5, 'Dark textMuted vs bgCard contrast');
    assert.ok(contrastRatio(dark.textOnAccent, dark.buttonBlue) >= 4.5, 'Dark textOnAccent vs buttonBlue contrast');
    assert.notEqual(light.chartGrid, dark.chartGrid);
    assert.notEqual(light.chartAxis, dark.chartAxis);
    assert.notEqual(light.chartEmptyScrim, dark.chartEmptyScrim);

    // Audit all 6 screens + Index.ets for dynamic themeMode and zero hardcoded static ThemeColors.<UPPER> / hex
    const screenFiles = [
      path.join(ETS_ROOT, 'ui', 'HomeTabView.ets'),
      path.join(ETS_ROOT, 'ui', 'ProfilesTabView.ets'),
      path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'),
      path.join(ETS_ROOT, 'ui', 'TrafficStatsView.ets'),
      path.join(ETS_ROOT, 'ui', 'SettingsTabView.ets'),
      path.join(ETS_ROOT, 'ui', 'DiagnosticsLogView.ets')
    ];
    for (const sf of screenFiles) {
      const src = fs.readFileSync(sf, 'utf8');
      assert.ok(src.includes('themeMode: AppThemeMode'), `${path.basename(sf)} must accept @Prop themeMode`);
      const staticColorLeak = src.match(/ThemeColors\.[A-Z_]+/g);
      assert.equal(staticColorLeak, null, `${path.basename(sf)} still has static dark ThemeColors: ${staticColorLeak}`);
      const hexLeak = src.match(/#[0-9A-Fa-f]{6,8}/g);
      assert.equal(hexLeak, null, `${path.basename(sf)} still has hardcoded hex color: ${hexLeak}`);
    }

    const indexSrc = fs.readFileSync(path.join(ETS_ROOT, 'pages', 'Index.ets'), 'utf8');
    assert.equal(indexSrc.match(/ThemeColors\.[A-Z_]+/g), null, 'Index.ets must not use static ThemeColors constants');

    const settingsSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SettingsTabView.ets'), 'utf8');
    assertLabel(settingsSrc, 'settingsThemeSystem', '跟随系统', "this.buildThemeOptionPill(this.t().settingsThemeSystem, 'system')");
    assertLabel(settingsSrc, 'settingsThemeLight', '白色浅色', "this.buildThemeOptionPill(this.t().settingsThemeLight, 'light')");
    assertLabel(settingsSrc, 'settingsThemeDark', '深色石墨', "this.buildThemeOptionPill(this.t().settingsThemeDark, 'dark')");

    const statsSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'TrafficStatsView.ets'), 'utf8');
    assert.ok(statsSrc.includes("@Watch('onThemeModeChanged')"), 'TrafficStatsView must redraw Canvas when themeMode changes');
  });

  test('4b. Flagship UI polish enforces unified ThemeMetrics grid across all 6 screens, 10 new 24x24 monochrome SVGs, enriched surface/gradient tokens, and replaces crude Unicode glyphs', () => {
    const { ThemeColors, ThemeMetrics } = ThemeTokensMod;
    assert.equal(ThemeMetrics.PAGE_H, 16);
    assert.equal(ThemeMetrics.CARD_RADIUS, 18);
    assert.ok(ThemeMetrics.TOUCH_MIN >= 44);

    // Verify all enriched surface, hairline, segmented, hero-gradient, icon-well & chart-gradient tokens exist in BOTH themes
    const requiredExtraTokens = [
      'bgCardSubtle',
      'borderHairline',
      'dividerColor',
      'cardShadow',
      'tabBarBg',
      'tabPillBg',
      'segmentedTrackBg',
      'segmentedActiveBg',
      'heroGradStart',
      'heroGradEnd',
      'heroIdleStart',
      'heroIdleEnd',
      'heroOuterGlow',
      'heroMidGlow',
      'iconWellBlueBg',
      'iconWellGreenBg',
      'iconWellPurpleBg',
      'iconWellAmberBg',
      'chartRxFillTop',
      'chartRxFillBottom',
      'chartTxFillTop',
      'chartTxFillBottom'
    ];
    for (const mode of ['dark', 'light']) {
      const p = ThemeColors.getPalette(mode);
      for (const key of requiredExtraTokens) {
        assert.equal(typeof p[key], 'string', `${mode} palette missing token ${key}`);
        assert.ok(p[key].length > 0, `${mode} palette token ${key} must be non-empty`);
      }
    }

    // Verify all 10 newly added monochrome 24x24 UI SVGs match strict single-color tintable vector spec
    const flagshipSvgs = [
      'ic_eco_leaf.svg',
      'ic_search.svg',
      'ic_clock.svg',
      'ic_layers_node.svg',
      'ic_shield_bg.svg',
      'ic_refresh_sync.svg',
      'ic_activity_pulse.svg',
      'ic_info_circle.svg',
      'ic_check.svg',
      'ic_lock_privacy.svg'
    ];
    for (const svgFile of flagshipSvgs) {
      const fp = path.join(MEDIA_DIR, svgFile);
      assert.ok(fs.existsSync(fp), `Missing flagship UI monochrome SVG: ${svgFile}`);
      const content = fs.readFileSync(fp, 'utf8');
      assert.ok(content.includes('<svg') && content.includes('viewBox="0 0 24 24"'), `${svgFile} must use 24x24 viewBox`);
      assert.ok(content.includes('fill="#000000"'), `${svgFile} must use monochrome #000000 fill for ArkUI tinting`);
      assert.ok(!content.includes('xlink:href') && !content.includes('<image'), `${svgFile} must be pure vector geometry`);
    }

    // All 6 UI screens must use unified ThemeMetrics grid and avoid mismatched margins or crude Unicode dots/info glyphs
    const sixScreens = [
      'HomeTabView.ets',
      'ProfilesTabView.ets',
      'SplitTunnelTabView.ets',
      'TrafficStatsView.ets',
      'SettingsTabView.ets',
      'DiagnosticsLogView.ets'
    ];
    for (const name of sixScreens) {
      const src = fs.readFileSync(path.join(ETS_ROOT, 'ui', name), 'utf8');
      assert.ok(src.includes('ThemeMetrics'), `${name} must use unified ThemeMetrics layout tokens`);
      assert.equal(src.includes("'ⓘ'"), false, `${name} must use ic_info_circle SVG instead of raw 'ⓘ'`);
      assert.equal(src.includes("'●'"), false, `${name} must use geometric dot/radio primitives instead of raw '●'`);
      assert.equal(src.includes("'○'"), false, `${name} must use geometric radio ring instead of raw '○'`);
    }

    // TrafficStatsView must align segmented toggle to unified 16vp page grid (no 92% width drift) & use gradient area fills
    const statsSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'TrafficStatsView.ets'), 'utf8');
    assert.equal(statsSrc.includes("width('92%')"), false, 'TrafficStatsView segmented bar must align flush to ThemeMetrics.PAGE_H');
    assert.ok(statsSrc.includes('createLinearGradient'), 'TrafficStatsView must render smooth vertical gradient area fills');
    assert.ok(statsSrc.includes('setLineDash'), 'TrafficStatsView must render subtle dashed horizontal gridlines');
  });
});

describe('Feedback ③: Single-Input Universal Auto-Import Parser Boundaries & Existing Config Safety', () => {
  const VALID_VLESS_REALITY = 'vless://11111111-1111-4111-8111-111111111111@edge-jp.example.invalid:443?encryption=none&security=reality&sni=www.example.com&fp=chrome&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=1a2b&type=tcp&flow=xtls-rprx-vision#Tokyo%20REALITY';
  const VALID_VLESS_TLS = 'vless://22222222-2222-4222-8222-222222222222@edge-sg.example.invalid:443?security=tls&sni=edge-sg.example.invalid&type=tcp#SG%20TLS';
  const VALID_TROJAN = 'trojan://superSecretTrojanPass999@edge-hk.example.invalid:443?sni=edge-hk.example.invalid#HK%20Trojan';
  const VALID_SS = `ss://${Buffer.from('chacha20-ietf-poly1305:ssSecretPass777').toString('base64')}@edge-us.example.invalid:8388#US%20SS`;
  const VALID_HY2 = 'hy2://hy2SecretPass555@edge-uk.example.invalid:443?sni=edge-uk.example.invalid#UK%20HY2';

  test('5. Universal parser classifies and validates single URI (all 5 protocols), mixed multi-line with inline Base64, Base64URL, HTTPS URL, and rejects plaintext HTTP without leaking secrets', () => {
    const { ProfileImportParser } = ProfileImportParserMod;

    // 5a. Empty / whitespace / zero-width
    const emptyRes = ProfileImportParser.parseUniversalInput(' \u200B \n\t ');
    assert.equal(emptyRes.detectedKind, 'empty');
    assert.equal(emptyRes.valid, false);
    assert.equal(emptyRes.requiresExplicitFetch, false);

    // 5b. All 5 supported single protocols including hy2:// alias
    for (const uri of [VALID_VLESS_REALITY, VALID_VLESS_TLS, VALID_TROJAN, VALID_SS, VALID_HY2]) {
      const res = ProfileImportParser.parseUniversalInput(uri);
      assert.equal(res.detectedKind, 'single_uri');
      assert.equal(res.valid, true, `Expected valid single URI for ${uri.slice(0, 12)}`);
      assert.equal(res.candidates.length, 1);
      assert.equal(res.requiresExplicitFetch, false);
    }

    // 5c. Mixed multi-line: valid VLESS + comment + dup VLESS + inline Base64(Trojan + HY2) + invalid vmess + broken VLESS + http:// + https://
    const inlineB64 = Buffer.from(`${VALID_TROJAN}\n${VALID_HY2}\n`, 'utf8').toString('base64');
    const mixedPaste = [
      '# user note comment',
      VALID_VLESS_REALITY,
      VALID_VLESS_REALITY, // duplicate within batch
      inlineB64,           // embedded Base64 line containing Trojan + HY2
      'vmess://eyJ2IjoiMiIsInBzIjoidGVzdCJ9',
      'vless://33333333-3333-4333-8333-333333333333@broken.example.invalid:443?security=reality#MissingPbk',
      'http://insecure.example.invalid/sub?token=plaintextTokenSecret',
      'https://sub.example.invalid/feed?token=inlineSubSecret'
    ].join('\n');

    const mixedRes = ProfileImportParser.parseUniversalInput(mixedPaste);
    assert.equal(mixedRes.detectedKind, 'mixed_multiline');
    assert.equal(mixedRes.valid, true);
    assert.equal(mixedRes.decodedFromBase64, true);
    assert.equal(mixedRes.candidates.length, 3, 'Should extract 3 distinct valid nodes (VLESS + Trojan + HY2)');
    assert.equal(mixedRes.duplicateCount, 1);
    assert.equal(mixedRes.invalidCount, 4);
    assert.ok(Array.isArray(mixedRes.failureReasons) && mixedRes.failureReasons.length === 4);

    // Ensure failureReasons explain failures clearly WITHOUT leaking UUIDs, passwords, or URL tokens
    const joinedReasons = mixedRes.failureReasons.join(' | ');
    assert.ok(joinedReasons.includes('vmess://'), 'Should identify unsupported scheme');
    assert.ok(joinedReasons.includes('HTTP'), 'Should explain HTTP rejection');
    assert.ok(!joinedReasons.includes('33333333-3333-4333-8333-333333333333'), 'Must never leak raw UUID');
    assert.ok(!joinedReasons.includes('plaintextTokenSecret'), 'Must never leak query token');
    assert.ok(!joinedReasons.includes('inlineSubSecret'), 'Must never leak subscription token');

    // 5d. Whole-body Base64URL subscription with line wraps
    const rawSub = `${VALID_VLESS_TLS}\n${VALID_SS}\n`;
    const b64Url = Buffer.from(rawSub, 'utf8').toString('base64url');
    const wrappedB64Url = `${b64Url.slice(0, 32)}\n${b64Url.slice(32)}`;
    const b64Res = ProfileImportParser.parseUniversalInput(wrappedB64Url);
    assert.equal(b64Res.detectedKind, 'base64_subscription');
    assert.equal(b64Res.valid, true);
    assert.equal(b64Res.decodedFromBase64, true);
    assert.equal(b64Res.candidates.length, 2);

    // 5e. Single HTTPS URL -> requiresExplicitFetch=true (NEVER fetches automatically!)
    const httpsRes = ProfileImportParser.parseUniversalInput('https://sub.example.invalid/v1/nodes?id=99');
    assert.equal(httpsRes.detectedKind, 'https_subscription');
    assert.equal(httpsRes.requiresExplicitFetch, true);
    assert.equal(httpsRes.valid, false);
    assert.equal(httpsRes.candidates.length, 0);

    // 5f. Plaintext HTTP URL -> rejected upfront with explicit reason
    const httpRes = ProfileImportParser.parseUniversalInput('http://sub.example.invalid/feed');
    assert.equal(httpRes.detectedKind, 'http_rejected');
    assert.equal(httpRes.requiresExplicitFetch, false);
    assert.equal(httpRes.valid, false);
    assert.ok(httpRes.failureReasons.some((r) => r.includes('HTTP')));

    // 5g. HTTPS URL with embedded userinfo or localhost -> rejected cleanly
    const badAuth = ProfileImportParser.parseUniversalInput('https://alice:myTopSecret@sub.example.invalid/feed');
    assert.equal(badAuth.requiresExplicitFetch, false);
    assert.equal(badAuth.valid, false);
    assert.ok(!badAuth.failureReasons.join(' ').includes('myTopSecret'), 'Must never echo password in error');
  });

  test('6. ProfilesTabView removes upfront type-selection tabs, keeps manual entry collapsed, has zero clipboard reads, and protects saved profiles on failed import', () => {
    const profilesUiSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'ProfilesTabView.ets'), 'utf8');
    assert.ok(!profilesUiSrc.includes('buildModePill'), 'Upfront import mode/type selector tabs must be removed');
    assert.ok(profilesUiSrc.includes('手动填写节点'), 'Manual entry must be demoted to collapsed advanced fallback');
    assert.ok(profilesUiSrc.includes('确认读取并添加') && profilesUiSrc.includes('this.confirmImportAction()'), 'HTTPS fetch must require explicit user tap');
    assert.ok(!profilesUiSrc.includes('pasteboard') && !profilesUiSrc.includes('getSystemPasteboard'), 'Must NEVER silently read clipboard');

    // Protect existing saved profiles when a subsequent parse or vault write fails
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { InMemoryCredentialVaultBackend, SecureCredentialVault } = SecureCredentialVaultMod;
    const { ProfileStore } = ProfileStoreMod;
    const { ProfileImportParser } = ProfileImportParserMod;

    const storage = new InMemoryStorageBackend();
    const vaultBackend = new InMemoryCredentialVaultBackend();
    const store = new ProfileStore(storage, new SecureCredentialVault(vaultBackend));

    const firstPreview = ProfileImportParser.parseUniversalInput(VALID_VLESS_REALITY);
    const save1 = store.commitCandidates(firstPreview.candidates, 'single_uri');
    assert.equal(save1.ok, true);
    const originalSelectedId = store.getSelectedProfileId();
    assert.equal(store.getProfileCount(), 1);

    // Simulate failed vault write on second import -> original saved profile and selection stay intact!
    vaultBackend.failPut = true;
    const secondPreview = ProfileImportParser.parseUniversalInput(VALID_TROJAN, store.getExistingDedupHashes());
    assert.equal(secondPreview.valid, true);
    const save2 = store.commitCandidates(secondPreview.candidates, 'single_uri');
    assert.equal(save2.ok, false);
    assert.equal(store.getProfileCount(), 1, 'Existing profile count must remain untouched on failure');
    assert.equal(store.getSelectedProfileId(), originalSelectedId, 'Existing selected profile must remain untouched');
  });
});

describe('Feedback ④: Continuous Tunnel Duration (~6m UI vs ~33m Go Core) & Honest Verification Separation', () => {
  function makeCoreMetrics(sessionId, uptimeMs, rxBytes = 0, txBytes = 0, running = true) {
    return {
      sessionId,
      running,
      uptimeMs,
      tunRxBytes: rxBytes,
      tunTxBytes: txBytes,
      startCount: 1,
      startFailureCount: 0,
      stopCount: 0,
      networkSwitches: 1,
      protectSuccess: 42,
      protectFailure: 0,
      heapAllocBytes: 4_000_000,
      heapSysBytes: 8_000_000,
      numGoroutine: 16,
      numGc: 6,
      memLimitMb: 40
    };
  }

  test('7. Real-device repro: cold UI reattach at minute 27 + 6 min later displays 33m continuous tunnel duration (NOT 6m), AND transient netLost preserves 33m', () => {
    const { TelemetryMetrics } = TelemetryMetricsMod;
    const tStart = 1_700_000_000_000;
    const t27m = tStart + 27 * 60 * 1000;
    const t33m = tStart + 33 * 60 * 1000;

    // Case A: Cold UI reattach after OS killed UI process at minute 27 while Go core kept running continuously
    const reattached = new TelemetryMetrics();
    // ConnectionController.reattachFromRuntimeIfActive() calls updateCoreMetrics BEFORE recordConnected(now, false)
    reattached.updateCoreMetrics(makeCoreMetrics(7, 27 * 60 * 1000, 12_000_000, 3_000_000, true), t27m);
    reattached.recordConnected(t27m, false);

    const snapAt33m = reattached.getSnapshot(t33m);
    assert.equal(snapAt33m.activeSessionUptimeMs, 6 * 60 * 1000, 'UI attach window is 6m');
    assert.equal(
      snapAt33m.continuousTunnelUptimeMs,
      33 * 60 * 1000,
      'Home continuous tunnel duration must stay anchored to Go core 33m (NEVER clobbered to 6m!)'
    );

    // Case B: Transient physical netLost at minute 27 while Go core (sessionId=7) never restarted
    const liveTel = new TelemetryMetrics();
    liveTel.recordConnected(tStart, false);
    liveTel.updateCoreMetrics(makeCoreMetrics(7, 27 * 60 * 1000, 12_000_000, 3_000_000, true), t27m);
    liveTel.recordDisconnect('network_lost', t27m, true, true); // preserveContinuousTunnel=true
    liveTel.recordConnected(t27m + 3_000, true);

    const snapAfterSwitch33m = liveTel.getSnapshot(t33m);
    assert.equal(snapAfterSwitch33m.postRecoveryUptimeMs, 6 * 60 * 1000 - 3_000);
    assert.equal(
      snapAfterSwitch33m.continuousTunnelUptimeMs,
      33 * 60 * 1000,
      'Transient physical network handoff must preserve 33m continuous tunnel duration'
    );

    // Case C: Real user stop MUST immediately clear continuousTunnelUptimeMs to 0 (no stale leak!)
    liveTel.recordDisconnect('user_manual_stop', t33m + 1_000, false, false);
    const snapStopped = liveTel.getSnapshot(t33m + 2_000);
    assert.equal(snapStopped.activeSessionUptimeMs, 0);
    assert.equal(snapStopped.continuousTunnelUptimeMs, 0);

    // Static check: ConnectionController anchors to em.sampledAtMs and passes continuousTunnelUptimeMs to notification card
    const ctrlSrc = fs.readFileSync(path.join(ETS_ROOT, 'core', 'ConnectionController.ets'), 'utf8');
    assert.ok(ctrlSrc.includes('em.sampledAtMs > 0'), 'ConnectionController must anchor core uptime to em.sampledAtMs');
    assert.ok(
      ctrlSrc.includes('telSnap.continuousTunnelUptimeMs'),
      'Notification card must display continuousTunnelUptimeMs instead of post-reattach UI timer'
    );
  });

  test('8. Honesty invariant: 33m core uptime + 15 MiB TUN transfer stats NEVER falsely mark connection as VERIFIED_USABLE without real E2E check', () => {
    const { ConnectionState } = ProbeModelsMod;
    const { ConnectionDiagnostics } = ConnectionDiagnosticsMod;

    const tunFlowing = ConnectionDiagnostics.assessTunForwarding(
      12_000_000,
      3_000_000,
      11_500_000,
      2_800_000,
      0,
      true,
      0,
      false
    );
    assert.equal(tunFlowing.observationState, 'ACTIVE_FLOWING');

    const untestedE2e = {
      status: 'UNTESTED',
      latencyMs: 0,
      checkedAtMs: 0,
      usedDirectFallback: false,
      detail: '尚未发起端到端核验'
    };

    const health = ConnectionDiagnostics.evaluateHealth(
      ConnectionState.CONNECTED,
      true,
      42,
      true,
      true,
      tunFlowing,
      untestedE2e,
      Date.now()
    );
    assert.equal(health.verdict, 'TUN_ACTIVE_E2E_UNVERIFIED');
    assert.equal(health.verificationStage, 'CORE_READY');
    assert.notEqual(health.verificationStage, 'VERIFIED_USABLE', 'Transfer stats & core uptime must NEVER be mislabeled as E2E verified');
  });
});
