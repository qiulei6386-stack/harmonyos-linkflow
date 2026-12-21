import test, { describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { stripTypeScriptTypes } from 'node:module';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');
const RAWFILE_RULES_DIR = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'resources', 'rawfile', 'rules');

const SELF_BUNDLE = 'com.linkflow.harmonyos.probe';

let tmpDir = '';
let ProbeModelsMod;
let FileStorageBackendMod;
let SmartRoutingRulesMod;
let RulePackManagerMod;
let AppSearchEngineMod;
let SplitTunnelStoreMod;
let SplitPlainLanguagePresenterMod;
let ProfileConfigManagerMod;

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

const nodeSha256Hasher = {
  sha256Hex(text) {
    return crypto.createHash('sha256').update(text, 'utf8').digest('hex');
  }
};

function loadRealRawfileBundle() {
  return {
    manifestJson: fs.readFileSync(path.join(RAWFILE_RULES_DIR, 'manifest.json'), 'utf8'),
    cnDomainsJson: fs.readFileSync(path.join(RAWFILE_RULES_DIR, 'cn_domains.json'), 'utf8'),
    cnIpJson: fs.readFileSync(path.join(RAWFILE_RULES_DIR, 'cn_ip.json'), 'utf8'),
    serviceGroupsJson: fs.readFileSync(path.join(RAWFILE_RULES_DIR, 'service_groups.json'), 'utf8')
  };
}

function makeDummyVlessProfile() {
  return {
    profileId: 'test-vless-synthetic',
    label: 'Synthetic Test Node',
    protocol: 'vless',
    server: 'edge.example.invalid',
    serverPort: 443,
    credential: '00000000-0000-4000-8000-000000000001',
    tlsEnabled: true,
    serverName: 'www.example.com',
    cipherMethod: 'aes-128-gcm',
    alterId: 0,
    reality: {
      publicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      shortId: 'a1b2c3d4',
      fingerprint: 'chrome',
      flow: 'xtls-rprx-vision'
    }
  };
}

function compileSingBoxForResolution(rpm, resolution) {
  const { ProfileConfigManager } = ProfileConfigManagerMod;
  const profile = makeDummyVlessProfile();
  const dnsPolicy = ProfileConfigManager.createDefaultDnsPolicy();
  const tunConfig = {
    tunAddressCidr: '10.88.0.2/24',
    mtu: 1400,
    stack: 'gvisor',
    splitMode: resolution.mode,
    splitBundleNames: resolution.mode === ProbeModelsMod.SplitTunnelMode.BYPASS_LIST
      ? resolution.blockedApplications
      : resolution.trustedApplications,
    acceptIpv6: true
  };
  const built = ProfileConfigManager.buildSingBoxConfig(
    profile,
    dnsPolicy,
    tunConfig,
    {
      routingPolicy: resolution.routingPolicy,
      enabledServiceIds: resolution.effectiveServiceIds,
      userDirectDomains: resolution.userDirectDomains,
      userProxyDomains: resolution.userProxyDomains,
      enableIpv6Rules: true
    },
    rpm.getServiceGroups(),
    rpm.getActiveCnDomainsPath(),
    rpm.getActiveCnIpPath()
  );
  assert.equal(built.valid, true, `sing-box config build failed: ${built.validation.errors.join('; ')}`);
  assert.equal(ProfileConfigManager.validateConfigJson(built.configJson).valid, true);
  return JSON.parse(built.configJson);
}

function findInlineRuleSet(parsedConfig, tag) {
  const list = parsedConfig.route && Array.isArray(parsedConfig.route.rule_set) ? parsedConfig.route.rule_set : [];
  return list.find((rs) => rs.tag === tag) || null;
}

function extractInlineSuffixesAndDomains(ruleSet) {
  const suffixes = new Set();
  const domains = new Set();
  if (!ruleSet || !Array.isArray(ruleSet.rules)) {
    return { suffixes, domains };
  }
  for (const r of ruleSet.rules) {
    if (Array.isArray(r.domain_suffix)) {
      for (const s of r.domain_suffix) {
        suffixes.add(s);
      }
    }
    if (Array.isArray(r.domain)) {
      for (const d of r.domain) {
        domains.add(d);
      }
    }
  }
  return { suffixes, domains };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-overseas-routing-'));
  const probePath = transpileRelFile('common/ProbeModels.ets', tmpDir);
  transpileRelFile('common/Sanitizer.ets', tmpDir);
  transpileRelFile('common/PresetCatalog.ets', tmpDir);
  transpileRelFile('common/SplitScopeFingerprint.ets', tmpDir);
  transpileRelFile('common/VpnConfigRules.ets', tmpDir);
  transpileRelFile('core/AppSearchCatalogData.ets', tmpDir);
  const searchPath = transpileRelFile('core/AppSearchEngine.ets', tmpDir);
  const rulesPath = transpileRelFile('core/SmartRoutingRules.ets', tmpDir);
  const storagePath = transpileRelFile('core/FileStorageBackend.ets', tmpDir);
  const rpmPath = transpileRelFile('core/RulePackManager.ets', tmpDir);
  transpileRelFile('core/ActiveScopeReceiptTracker.ets', tmpDir);
  transpileRelFile('core/PresetCardStatusFormatter.ets', tmpDir);
  transpileRelFile('core/SplitServiceNodeRules.ets', tmpDir);
  const splitPath = transpileRelFile('core/SplitTunnelStore.ets', tmpDir);
  const presenterPath = transpileRelFile('core/SplitPlainLanguagePresenter.ets', tmpDir);
  transpileRelFile('core/MiniBoxRoutingCompiler.ets', tmpDir);
  const pcmPath = transpileRelFile('core/ProfileConfigManager.ets', tmpDir);

  ProbeModelsMod = await import(pathToFileURL(probePath).href);
  FileStorageBackendMod = await import(pathToFileURL(storagePath).href);
  SmartRoutingRulesMod = await import(pathToFileURL(rulesPath).href);
  RulePackManagerMod = await import(pathToFileURL(rpmPath).href);
  AppSearchEngineMod = await import(pathToFileURL(searchPath).href);
  SplitTunnelStoreMod = await import(pathToFileURL(splitPath).href);
  SplitPlainLanguagePresenterMod = await import(pathToFileURL(presenterPath).href);
  ProfileConfigManagerMod = await import(pathToFileURL(pcmPath).href);
});

after(() => {
  if (tmpDir) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('1. Offline-Repro Search Fixes, Single-Char X Precision, Traditional/Full-Width & 40+ Overseas Services', () => {
  test('1.1 Fixes all c2b2824 offline repro gaps: Messenger #1 (not Signal), X single-char zero noise, Traditional/aliases', () => {
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const store = new SplitTunnelStore(new InMemoryStorageBackend());

    // Repro #1: Messenger MUST rank #1 Messenger (NOT Signal!), while "Signal Messenger" still ranks #1 Signal
    const messengerHits = store.searchCatalogApps('Messenger', 'all');
    assert.ok(messengerHits.length >= 1);
    assert.equal(messengerHits[0].candidate.name, 'Messenger');
    assert.equal(messengerHits[0].candidate.stableId, 'cand_121_messenger');
    assert.deepEqual(messengerHits[0].candidate.linkedServiceIds, ['messenger_core']);

    const signalMessengerHits = store.searchCatalogApps('Signal Messenger', 'all');
    assert.ok(signalMessengerHits.length >= 1);
    assert.equal(signalMessengerHits[0].candidate.name, 'Signal');
    assert.deepEqual(signalMessengerHits[0].candidate.linkedServiceIds, ['signal_core']);

    // Repro #2: Single-character X / x / Ｘ MUST exact-match ONLY X with ZERO false hits from Firefox/Netflix/Dropbox/etc.
    for (const q of ['X', 'x', 'Ｘ']) {
      const hits = store.searchCatalogApps(q, 'all');
      assert.equal(hits.length, 1, `Single-char query "${q}" must ONLY match X (got ${hits.map((h) => h.candidate.name).join(', ')})`);
      assert.equal(hits[0].candidate.name, 'X');
      assert.deepEqual(hits[0].candidate.linkedServiceIds, ['x_twitter_core']);
    }

    // Repro #3: First-batch must-haves across Chinese, Traditional Chinese, English, old names, abbreviations, full-width
    const firstBatchQueries = [
      ['Facebook', 'Facebook', 'facebook_core'],
      ['FB', 'Facebook', 'facebook_core'],
      ['ＦＢ', 'Facebook', 'facebook_core'],
      ['脸书', 'Facebook', 'facebook_core'],
      ['臉書', 'Facebook', 'facebook_core'],
      ['facebook.com', 'Facebook', 'facebook_core'],
      ['Twitter', 'X', 'x_twitter_core'],
      ['推特', 'X', 'x_twitter_core'],
      ['推特网', 'X', 'x_twitter_core'],
      ['推特網', 'X', 'x_twitter_core'],
      ['小蓝鸟', 'X', 'x_twitter_core'],
      ['Facebook Messenger', 'Messenger', 'messenger_core'],
      ['脸书聊天', 'Messenger', 'messenger_core'],
      ['臉書聊天', 'Messenger', 'messenger_core'],
      ['Instagram', 'Instagram', 'instagram_core'],
      ['IG', 'Instagram', 'instagram_core'],
      ['Ins', 'Instagram', 'instagram_core'],
      ['照片墙', 'Instagram', 'instagram_core'],
      ['照片牆', 'Instagram', 'instagram_core'],
      ['Threads', 'Threads', 'threads_core'],
      ['串文', 'Threads', 'threads_core'],
      ['Reddit', 'Reddit', 'reddit_core'],
      ['红迪', 'Reddit', 'reddit_core'],
      ['紅迪', 'Reddit', 'reddit_core']
    ];
    for (const [query, expectedName, expectedServiceId] of firstBatchQueries) {
      const hits = store.searchCatalogApps(query, 'all');
      assert.ok(hits.length >= 1, `Query "${query}" returned 0 hits`);
      assert.equal(hits[0].candidate.name, expectedName, `Query "${query}" expected "${expectedName}", got "${hits[0].candidate.name}"`);
      assert.ok(
        hits[0].candidate.linkedServiceIds.includes(expectedServiceId),
        `Query "${query}" (${expectedName}) missing linkedServiceId "${expectedServiceId}"`
      );
      assert.equal(hits[0].effectiveIdentityStatus, 'unverified_candidate');
      assert.equal(hits[0].effectiveBundleName, '');
    }
  });

  test('1.2 All 40+ requested overseas high-frequency services resolve cleanly with verified website rules and honest identity status', () => {
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const store = new SplitTunnelStore(new InMemoryStorageBackend());

    const expectedCatalogQueries = [
      ['WhatsApp', 'WhatsApp', 'whatsapp_core'],
      ['WA', 'WhatsApp', 'whatsapp_core'],
      ['Telegram', 'Telegram', 'telegram_core'],
      ['电报', 'Telegram', 'telegram_core'],
      ['電報', 'Telegram', 'telegram_core'],
      ['Signal', 'Signal', 'signal_core'],
      ['Discord', 'Discord', 'discord_core'],
      ['LINE', 'LINE', 'line_core'],
      ['連我', 'LINE', 'line_core'],
      ['Snapchat', 'Snapchat', 'snapchat_core'],
      ['阅后即焚', 'Snapchat', 'snapchat_core'],
      ['LinkedIn', 'LinkedIn', 'linkedin_core'],
      ['领英', 'LinkedIn', 'linkedin_core'],
      ['領英', 'LinkedIn', 'linkedin_core'],
      ['Pinterest', 'Pinterest', 'pinterest_core'],
      ['Bluesky', 'Bluesky', 'bluesky_core'],
      ['bsky', 'Bluesky', 'bluesky_core'],
      ['TikTok', 'TikTok', 'tiktok_core'],
      ['國際版抖音', 'TikTok', 'tiktok_core'],
      ['YouTube', 'YouTube', 'google_youtube'],
      ['油管', 'YouTube', 'google_youtube'],
      ['Netflix', 'Netflix', 'netflix_core'],
      ['網飛', 'Netflix', 'netflix_core'],
      ['Twitch', 'Twitch', 'twitch_core'],
      ['Spotify', 'Spotify', 'spotify_core'],
      ['聲田', 'Spotify', 'spotify_core'],
      ['Disney+', 'Disney+', 'disney_plus_core'],
      ['迪士尼+', 'Disney+', 'disney_plus_core'],
      ['Prime Video', 'Prime Video', 'prime_video_core'],
      ['亞馬遜視頻', 'Prime Video', 'prime_video_core'],
      ['Apple Music', 'Apple Music', 'apple_music_core'],
      ['蘋果音樂', 'Apple Music', 'apple_music_core'],
      ['ChatGPT', 'ChatGPT', 'openai_chatgpt_web'],
      ['Gemini', 'Gemini', 'google_gemini'],
      ['Claude', 'Claude', 'claude_core'],
      ['Grok', 'Grok', 'grok_core'],
      ['xAI', 'Grok', 'grok_core'],
      ['Copilot', 'Microsoft Copilot', 'copilot_core'],
      ['Perplexity', 'Perplexity', 'perplexity_core'],
      ['pplx', 'Perplexity', 'perplexity_core'],
      ['Google 搜索', 'Google 搜索', 'google_search'],
      ['Gmail', 'Gmail', 'google_gmail'],
      ['Google Maps', 'Google Maps', 'google_maps'],
      ['Google Photos', 'Google Photos', 'google_photos'],
      ['Google Drive', 'Google Drive', 'google_drive'],
      ['Google Docs', 'Google Docs', 'google_workspace_docs'],
      ['Google Sheets', 'Google Sheets', 'google_workspace_docs'],
      ['Google Slides', 'Google Slides', 'google_workspace_docs'],
      ['Google 日历', 'Google 日历', 'google_calendar'],
      ['Google 翻译', 'Google 翻译', 'google_translate'],
      ['Google Meet', 'Google Meet', 'google_meet'],
      ['Play Store', 'Google Play 商店', 'google_play'],
      ['Outlook', 'Outlook', 'outlook_core'],
      ['Hotmail', 'Outlook', 'outlook_core'],
      ['Teams', 'Microsoft Teams', 'teams_core'],
      ['Slack', 'Slack', 'slack_core'],
      ['Zoom', 'Zoom Workplace', 'zoom_core'],
      ['Notion', 'Notion', 'notion_core'],
      ['Dropbox', 'Dropbox', 'dropbox_core'],
      ['OneDrive', 'OneDrive', 'onedrive_core'],
      ['微軟雲盤', 'OneDrive', 'onedrive_core'],
      ['GitHub', 'GitHub', 'github_core'],
      ['GitLab', 'GitLab', 'gitlab_core'],
      ['Steam', 'Steam', 'steam_core'],
      ['Amazon', 'Amazon', 'amazon_core'],
      ['亞馬遜', 'Amazon', 'amazon_core'],
      ['eBay', 'eBay', 'ebay_core'],
      ['Wikipedia', 'Wikipedia', 'wikipedia_core'],
      ['維基百科', 'Wikipedia', 'wikipedia_core']
    ];

    for (const [query, expectedName, expectedServiceId] of expectedCatalogQueries) {
      const hits = store.searchCatalogApps(query, 'all');
      assert.ok(hits.length >= 1, `Query "${query}" returned 0 hits`);
      assert.equal(hits[0].candidate.name, expectedName, `Query "${query}" expected "${expectedName}", got "${hits[0].candidate.name}"`);
      assert.ok(
        hits[0].candidate.linkedServiceIds.includes(expectedServiceId),
        `Expected ${expectedName} to link ${expectedServiceId}, got ${hits[0].candidate.linkedServiceIds.join(',')}`
      );
      // Zero guessed Android package names
      assert.equal(hits[0].effectiveBundleName, '');
      assert.equal(hits[0].effectiveIdentityStatus, 'unverified_candidate');
    }

    // Verify compact primary quick shortcuts (6) +「更多应用」curated list + preserved priority 3
    const quick6 = store.getPrimaryQuickShortcuts();
    assert.deepEqual(
      quick6.map((x) => x.candidate.name),
      ['QQ', '微信', 'WhatsApp', 'Facebook', 'X', 'Instagram']
    );
    const moreApps = store.getMoreCommonApps();
    assert.ok(moreApps.length >= 40);
    assert.equal(moreApps[0].candidate.name, 'Messenger');
    assert.equal(moreApps[1].candidate.name, 'Threads');
    assert.equal(moreApps[2].candidate.name, 'Reddit');
    assert.deepEqual(
      store.getPriorityVerificationApps().map((x) => x.candidate.name),
      ['QQ', '微信', 'WhatsApp']
    );
  });
});

describe('2. First-Batch Services End-to-End in designated_only Mode (Search -> Option -> Real sing-box Config -> Routing/DNS -> Revert)', () => {
  const firstBatchCases = [
    {
      query: '臉書',
      name: 'Facebook',
      stableId: 'cand_017_facebook',
      serviceId: 'facebook_core',
      expectedSuffixesInConfig: ['facebook.com', 'fbcdn.net', 'fb.com', 'fb.me'],
      positiveHosts: ['www.facebook.com', 'm.facebook.com', 'scontent.fbcdn.net', 'static.xx.fbcdn.net', 'fb.me'],
      negativeHosts: ['www.instagram.com', 'www.threads.net', 'www.messenger.com', 'web.whatsapp.com', 'about.meta.com', 'x.com', 'www.baidu.com', 'weixin.qq.com']
    },
    {
      query: 'Ｘ',
      name: 'X',
      stableId: 'cand_016_x',
      serviceId: 'x_twitter_core',
      expectedSuffixesInConfig: ['x.com', 'twitter.com', 'twimg.com', 't.co'],
      positiveHosts: ['x.com', 'api.x.com', 'twitter.com', 'pbs.twimg.com', 'video.twimg.com', 't.co', 'tweetdeck.com'],
      negativeHosts: ['grok.com', 'api.x.ai', 'www.facebook.com', 'www.reddit.com', 'www.baidu.com', 'weixin.qq.com']
    },
    {
      query: 'Messenger',
      name: 'Messenger',
      stableId: 'cand_121_messenger',
      serviceId: 'messenger_core',
      expectedSuffixesInConfig: ['messenger.com', 'm.me', 'msngr.com'],
      positiveHosts: ['www.messenger.com', 'm.me', 'msngr.com'],
      negativeHosts: ['www.facebook.com', 'www.instagram.com', 'signal.org', 'web.whatsapp.com', 'www.baidu.com', 'weixin.qq.com']
    },
    {
      query: 'IG',
      name: 'Instagram',
      stableId: 'cand_018_instagram',
      serviceId: 'instagram_core',
      expectedSuffixesInConfig: ['instagram.com', 'cdninstagram.com', 'instagr.am', 'ig.me'],
      positiveHosts: ['www.instagram.com', 'scontent.cdninstagram.com', 'instagr.am', 'ig.me'],
      negativeHosts: ['www.facebook.com', 'www.threads.net', 'www.messenger.com', 'web.whatsapp.com', 'www.baidu.com', 'weixin.qq.com']
    },
    {
      query: 'Threads',
      name: 'Threads',
      stableId: 'cand_019_threads',
      serviceId: 'threads_core',
      expectedSuffixesInConfig: ['threads.net', 'threads.com'],
      positiveHosts: ['www.threads.net', 'www.threads.com'],
      negativeHosts: ['www.instagram.com', 'www.facebook.com', 'www.messenger.com', 'www.baidu.com', 'weixin.qq.com']
    },
    {
      query: '紅迪',
      name: 'Reddit',
      stableId: 'cand_020_reddit',
      serviceId: 'reddit_core',
      expectedSuffixesInConfig: ['reddit.com', 'redd.it', 'redditmedia.com', 'redditstatic.com'],
      positiveHosts: ['www.reddit.com', 'old.reddit.com', 'i.redd.it', 'v.redd.it', 'styles.redditmedia.com', 'www.redditstatic.com'],
      negativeHosts: ['www.facebook.com', 'x.com', 'www.baidu.com', 'weixin.qq.com']
    }
  ];

  for (const tc of firstBatchCases) {
    test(`2.${tc.name}: designated_only search -> option -> sing-box config -> positive/negative DNS+route -> clean revert`, () => {
      const { InMemoryStorageBackend } = FileStorageBackendMod;
      const { RulePackManager } = RulePackManagerMod;
      const { SplitTunnelStore } = SplitTunnelStoreMod;
      const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;
      const { SmartRoutingRules } = SmartRoutingRulesMod;

      const storage = new InMemoryStorageBackend();
      const rpm = new RulePackManager(storage, nodeSha256Hasher, '/sandbox/rules', loadRealRawfileBundle());
      const store = new SplitTunnelStore(storage);
      store.setServiceGroupsDocument(rpm.getServiceGroups());

      // Switch strictly to designated_only (NOT overseas_proxy fallback!) so ONLY explicitly enabled service rules proxy!
      assert.equal(store.setRoutingPolicy('designated_only', SELF_BUNDLE).ok, true);
      const baseRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
      assert.equal(baseRes.routingPolicy, 'designated_only');
      assert.deepEqual(baseRes.effectiveServiceIds, []);

      // 1. Search by alias/Traditional/single-char query
      const hits = store.searchCatalogApps(tc.query, 'all');
      assert.ok(hits.length >= 1);
      assert.equal(hits[0].candidate.stableId, tc.stableId);

      // 2. Check honest website-vs-App separation in SplitPlainLanguagePresenter
      const plan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(
        hits[0],
        'auto',
        baseRes,
        store.getAllApps(),
        rpm.getServiceGroups(),
        null
      );
      assert.equal(plan.isWebsiteRuleOnly, true);
      assert.equal(plan.isIdentityVerified, false);
      assert.equal(plan.options[1].enabled, true, `${tc.name}: 总是用 VPN must be enabled for browser website`);
      assert.equal(plan.options[2].enabled, false, `${tc.name}: 不用 VPN must stay disabled until native identity verified`);
      assert.ok(
        plan.options[1].effectLine.includes(`只影响浏览器里的 ${tc.name} 网站，不影响 ${tc.name} 应用`),
        `Expected honest browser-only scope copy, got: ${plan.options[1].effectLine}`
      );
      assert.equal(SplitPlainLanguagePresenter.findForbiddenJargon(plan.options[1].effectLine), '');

      // 3. Apply force_vpn -> requires explicit scope confirmation (zero silent expansion!)
      const mut = store.setAppException(tc.stableId, 'force_vpn', SELF_BUNDLE);
      assert.equal(mut.ok, true);
      const unconfirmedRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
      assert.equal(unconfirmedRes.requiresScopeConfirmation, true);
      assert.ok(unconfirmedRes.effectiveServiceIds.includes(tc.serviceId));

      store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
      const confirmedRes = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
      assert.equal(confirmedRes.valid, true);
      assert.equal(confirmedRes.requiresScopeConfirmation, false);
      assert.deepEqual(confirmedRes.effectiveServiceIds, [tc.serviceId]);

      // 4. Compile REAL sing-box v1.14.9 JSON and inspect lf-services-proxy + dns.rules + route.final
      const parsedConfig = compileSingBoxForResolution(rpm, confirmedRes);
      assert.equal(parsedConfig.route.final, 'direct');
      assert.equal(parsedConfig.dns.final, 'dns-direct');
      const svcRs = findInlineRuleSet(parsedConfig, 'lf-services-proxy');
      assert.ok(svcRs !== null, `Compiled sing-box config for ${tc.name} missing lf-services-proxy rule_set`);
      const { suffixes } = extractInlineSuffixesAndDomains(svcRs);
      for (const expectedSuffix of tc.expectedSuffixesInConfig) {
        assert.ok(suffixes.has(expectedSuffix), `${tc.name} lf-services-proxy missing suffix ${expectedSuffix}`);
      }
      const dnsUsesServices = (parsedConfig.dns.rules || []).some(
        (r) => Array.isArray(r.rule_set) && r.rule_set.includes('lf-services-proxy') && r.server === 'dns-remote'
      );
      assert.equal(dnsUsesServices, true, `${tc.name} dns.rules must route lf-services-proxy to dns-remote`);

      // 5. Evaluate positive (main/login/CDN) and negative (isolation + CN direct) targets
      const routingSelection = {
        routingPolicy: confirmedRes.routingPolicy,
        enabledServiceIds: confirmedRes.effectiveServiceIds,
        userDirectDomains: confirmedRes.userDirectDomains,
        userProxyDomains: confirmedRes.userProxyDomains,
        enableIpv6Rules: true
      };
      for (const host of tc.positiveHosts) {
        const evalRes = SmartRoutingRules.evaluateTarget(
          host,
          routingSelection,
          rpm.getServiceGroups(),
          rpm.getCnFullDomains(),
          rpm.getCnDomainSuffixes(),
          rpm.getCnIpCidrs()
        );
        assert.equal(evalRes.outbound, 'proxy', `${tc.name} positive host ${host} expected proxy, got ${evalRes.outbound} (${evalRes.priorityLayer})`);
        assert.equal(evalRes.dnsServer, 'dns-remote', `${tc.name} positive host ${host} expected dns-remote`);
        assert.equal(evalRes.priorityLayer, 'designated_service');
      }
      for (const negHost of tc.negativeHosts) {
        const evalRes = SmartRoutingRules.evaluateTarget(
          negHost,
          routingSelection,
          rpm.getServiceGroups(),
          rpm.getCnFullDomains(),
          rpm.getCnDomainSuffixes(),
          rpm.getCnIpCidrs()
        );
        assert.equal(evalRes.outbound, 'direct', `${tc.name} negative host ${negHost} spilled over to proxy (${evalRes.priorityLayer})!`);
        assert.equal(evalRes.dnsServer, 'dns-direct');
      }

      // 6. Revert to auto + reload from storage -> ZERO residual service rules in store & compiled sing-box JSON!
      assert.equal(store.setAppException(tc.stableId, 'auto', SELF_BUNDLE).ok, true);
      const reloaded = new SplitTunnelStore(storage);
      reloaded.setServiceGroupsDocument(rpm.getServiceGroups());
      const afterRevert = reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE);
      assert.deepEqual(afterRevert.enabledServiceIds, []);
      assert.deepEqual(afterRevert.effectiveServiceIds, []);
      assert.equal(reloaded.getAppExceptions().length, 0);

      const revertedConfig = compileSingBoxForResolution(rpm, afterRevert);
      assert.equal(findInlineRuleSet(revertedConfig, 'lf-services-proxy'), null, `${tc.name} revert left stale lf-services-proxy!`);
      const recheckHost = SmartRoutingRules.evaluateTarget(
        tc.positiveHosts[0],
        {
          routingPolicy: 'designated_only',
          enabledServiceIds: afterRevert.effectiveServiceIds,
          userDirectDomains: [],
          userProxyDomains: [],
          enableIpv6Rules: true
        },
        rpm.getServiceGroups(),
        rpm.getCnFullDomains(),
        rpm.getCnDomainSuffixes(),
        rpm.getCnIpCidrs()
      );
      assert.equal(recheckHost.outbound, 'direct');
    });
  }
});

describe('3. High-Frequency Overseas Isolation Matrix (Zero Vendor / Public CDN / CN Spillover)', () => {
  test('3.1 TikTok vs Douyin, Steam vs SteamChina, Amazon vs AWS/Prime/Twitch, Apple Music vs apple.com, Grok vs X, Microsoft sub-services', () => {
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { RulePackManager } = RulePackManagerMod;
    const { SmartRoutingRules } = SmartRoutingRulesMod;

    const rpm = new RulePackManager(new InMemoryStorageBackend(), nodeSha256Hasher, '/sandbox/rules', loadRealRawfileBundle());
    const svcDoc = rpm.getServiceGroups();
    const cnFull = rpm.getCnFullDomains();
    const cnSuffixes = rpm.getCnDomainSuffixes();
    const cnCidrs = rpm.getCnIpCidrs();

    const isolationCases = [
      {
        serviceId: 'tiktok_core',
        pos: ['www.tiktok.com', 'v16.tiktokcdn.com', 'api.tiktokv.com'],
        neg: ['www.douyin.com', 'www.bytedance.com', 'www.baidu.com']
      },
      {
        serviceId: 'steam_core',
        pos: ['store.steampowered.com', 'steamcommunity.com', 'shared.akamai.steamstatic.com'],
        neg: ['store.steamchina.com', 'www.baidu.com']
      },
      {
        serviceId: 'amazon_core',
        pos: ['www.amazon.com', 'www.amazon.co.jp', 'images-na.ssl-images-amazon.com', 'm.media-amazon.com'],
        neg: ['s3.amazonaws.com', 'www.primevideo.com', 'www.twitch.tv', 'www.baidu.com']
      },
      {
        serviceId: 'prime_video_core',
        pos: ['www.primevideo.com', 'aiv-cdn.net', 'www.amazonvideo.com'],
        neg: ['www.amazon.com', 's3.amazonaws.com', 'www.twitch.tv']
      },
      {
        serviceId: 'twitch_core',
        pos: ['www.twitch.tv', 'static-cdn.jtvnw.net', 'usher.ttvnw.net'],
        neg: ['www.amazon.com', 'www.primevideo.com', 's3.amazonaws.com']
      },
      {
        serviceId: 'apple_music_core',
        pos: ['music.apple.com'],
        neg: ['www.apple.com', 'www.icloud.com', 'apps.apple.com']
      },
      {
        serviceId: 'grok_core',
        pos: ['grok.com', 'api.x.ai'],
        neg: ['x.com', 'twitter.com', 'pbs.twimg.com']
      },
      {
        serviceId: 'copilot_core',
        pos: ['copilot.microsoft.com', 'copilot.cloud.microsoft', 'githubcopilot.com'],
        neg: ['www.microsoft.com', 'www.bing.com', 'outlook.live.com']
      },
      {
        serviceId: 'outlook_core',
        pos: ['outlook.live.com', 'outlook.office.com', 'www.hotmail.com'],
        neg: ['www.microsoft.com', 'onedrive.live.com', 'teams.microsoft.com']
      },
      {
        serviceId: 'onedrive_core',
        pos: ['onedrive.live.com', '1drv.ms', 'contoso.sharepoint.com'],
        neg: ['www.microsoft.com', 'outlook.live.com', 'teams.microsoft.com']
      },
      {
        serviceId: 'teams_core',
        pos: ['teams.microsoft.com', 'teams.live.com', 'web.skype.com'],
        neg: ['www.microsoft.com', 'outlook.live.com', 'onedrive.live.com']
      },
      {
        serviceId: 'telegram_core',
        pos: ['web.telegram.org', 't.me', 'telegra.ph'],
        neg: ['weixin.qq.com', 'web.whatsapp.com']
      },
      {
        serviceId: 'signal_core',
        pos: ['signal.org', 'updates.signal.org', 'signal.me'],
        neg: ['www.messenger.com', 'web.whatsapp.com']
      },
      {
        serviceId: 'discord_core',
        pos: ['discord.com', 'cdn.discordapp.com', 'discord.gg'],
        neg: ['slack.com', 'www.baidu.com']
      },
      {
        serviceId: 'line_core',
        pos: ['line.me', 'obs.line-scdn.net', 'lin.ee'],
        neg: ['www.naver.com', 'weixin.qq.com']
      },
      {
        serviceId: 'snapchat_core',
        pos: ['web.snapchat.com', 'cf-st.sc-cdn.net', 'www.bitmoji.com'],
        neg: ['www.instagram.com', 'www.baidu.com']
      },
      {
        serviceId: 'linkedin_core',
        pos: ['www.linkedin.com', 'media.licdn.com', 'lnkd.in'],
        neg: ['www.microsoft.com', 'www.baidu.com']
      },
      {
        serviceId: 'pinterest_core',
        pos: ['www.pinterest.com', 'i.pinimg.com', 'pin.it'],
        neg: ['www.instagram.com', 'www.baidu.com']
      },
      {
        serviceId: 'bluesky_core',
        pos: ['bsky.app', 'bsky.social'],
        neg: ['x.com', 'www.threads.net']
      },
      {
        serviceId: 'netflix_core',
        pos: ['www.netflix.com', 'assets.nflxext.com', 'ipv4-c001.nflxvideo.net'],
        neg: ['www.disneyplus.com', 'www.baidu.com']
      },
      {
        serviceId: 'spotify_core',
        pos: ['open.spotify.com', 'i.scdn.co', 'spoti.fi'],
        neg: ['music.apple.com', 'www.baidu.com']
      },
      {
        serviceId: 'disney_plus_core',
        pos: ['www.disneyplus.com', 'prod-ripcut-delivery.disney-plus.net', 'global.edge.bamgrid.com'],
        neg: ['www.netflix.com', 'www.disney.com']
      },
      {
        serviceId: 'claude_core',
        pos: ['claude.ai', 'www.anthropic.com', 'cdn.claudeusercontent.com'],
        neg: ['chatgpt.com', 'grok.com']
      },
      {
        serviceId: 'perplexity_core',
        pos: ['www.perplexity.ai', 'pplx.ai'],
        neg: ['chatgpt.com', 'claude.ai']
      },
      {
        serviceId: 'slack_core',
        pos: ['app.slack.com', 'a.slack-edge.com', 'files.slack.com'],
        neg: ['discord.com', 'teams.microsoft.com']
      },
      {
        serviceId: 'zoom_core',
        pos: ['zoom.us', 'us06web.zoom.us', 'st1.zoomcdn.com'],
        neg: ['meet.google.com', 'teams.microsoft.com']
      },
      {
        serviceId: 'notion_core',
        pos: ['www.notion.so', 'public.notion.site', 'www.notion-static.com'],
        neg: ['docs.google.com', 'www.baidu.com']
      },
      {
        serviceId: 'dropbox_core',
        pos: ['www.dropbox.com', 'dl.dropboxusercontent.com', 'cfl.dropboxstatic.com'],
        neg: ['drive.google.com', 'onedrive.live.com']
      },
      {
        serviceId: 'github_core',
        pos: ['github.com', 'raw.githubusercontent.com', 'github.githubassets.com', 'ghcr.io'],
        neg: ['gitlab.com', 'www.microsoft.com']
      },
      {
        serviceId: 'gitlab_core',
        pos: ['gitlab.com', 'assets.gitlab-static.net', 'about.gitlab.io'],
        neg: ['github.com', 'www.baidu.com']
      },
      {
        serviceId: 'ebay_core',
        pos: ['www.ebay.com', 'i.ebayimg.com', 'ir.ebaystatic.com'],
        neg: ['www.amazon.com', 'www.baidu.com']
      },
      {
        serviceId: 'wikipedia_core',
        pos: ['en.wikipedia.org', 'zh.wikipedia.org', 'upload.wikimedia.org', 'www.wikidata.org'],
        neg: ['www.baidu.com', 'weixin.qq.com']
      },
      {
        serviceId: 'google_play',
        pos: ['play.google.com', 'play.googleapis.com', 'tv.google.com'],
        neg: ['www.baidu.com', 'weixin.qq.com']
      }
    ];

    for (const ic of isolationCases) {
      const sel = {
        routingPolicy: 'designated_only',
        enabledServiceIds: [ic.serviceId],
        userDirectDomains: [],
        userProxyDomains: [],
        enableIpv6Rules: true
      };
      for (const p of ic.pos) {
        const res = SmartRoutingRules.evaluateTarget(p, sel, svcDoc, cnFull, cnSuffixes, cnCidrs);
        assert.equal(res.outbound, 'proxy', `[${ic.serviceId}] positive ${p} expected proxy, got ${res.outbound}`);
        assert.equal(res.dnsServer, 'dns-remote');
      }
      for (const n of ic.neg) {
        const res = SmartRoutingRules.evaluateTarget(n, sel, svcDoc, cnFull, cnSuffixes, cnCidrs);
        assert.equal(res.outbound, 'direct', `[${ic.serviceId}] negative ${n} spilled over to proxy (${res.priorityLayer})!`);
        assert.equal(res.dnsServer, 'dns-direct');
      }
    }
  });
});

describe('4. Auto Mode Add/Cancel/Revert, Manual Direct Conflict, BYPASS_LIST Exclusion & v1->v2 Rule Pack Upgrade Safety', () => {
  test('4.1 Auto mode (overseas_proxy): add Facebook & X, cancel expansion leaves ZERO residue; confirm + reload + revert leaves ZERO residue', () => {
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { RulePackManager } = RulePackManagerMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;

    const storage = new InMemoryStorageBackend();
    const rpm = new RulePackManager(storage, nodeSha256Hasher, '/sandbox/rules', loadRealRawfileBundle());
    const store = new SplitTunnelStore(storage);
    store.setServiceGroupsDocument(rpm.getServiceGroups());

    // Start in conservative default (overseas_proxy + browser-only)
    assert.equal(store.getRoutingPolicy(), 'overseas_proxy');
    assert.equal(store.resolveEffectiveSplitConfig(SELF_BUNDLE).requiresScopeConfirmation, false);

    // Add Facebook in auto mode -> cancel expansion -> ZERO residual exception or service!
    assert.equal(store.setAppException('cand_017_facebook', 'force_vpn', SELF_BUNDLE).ok, true);
    assert.equal(store.resolveEffectiveSplitConfig(SELF_BUNDLE).requiresScopeConfirmation, true);
    store.cancelPendingScopeExpansion();
    const afterCancel = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.deepEqual(afterCancel.enabledServiceIds, []);
    assert.deepEqual(afterCancel.effectiveServiceIds, []);
    assert.equal(store.getAppExceptions().length, 0);

    // Add Facebook + X, confirm, cold-reload, then revert both to auto
    assert.equal(store.setAppException('cand_017_facebook', 'force_vpn', SELF_BUNDLE).ok, true);
    assert.equal(store.setAppException('cand_016_x', 'force_vpn', SELF_BUNDLE).ok, true);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    const reloaded = new SplitTunnelStore(storage);
    reloaded.setServiceGroupsDocument(rpm.getServiceGroups());
    const resReloaded = reloaded.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.equal(resReloaded.requiresScopeConfirmation, false);
    assert.ok(resReloaded.effectiveServiceIds.includes('facebook_core'));
    assert.ok(resReloaded.effectiveServiceIds.includes('x_twitter_core'));

    // Revert both -> zero residual services in persisted store AND compiled sing-box JSON
    assert.equal(reloaded.setAppException('cand_017_facebook', 'auto', SELF_BUNDLE).ok, true);
    assert.equal(reloaded.setAppException('cand_016_x', 'auto', SELF_BUNDLE).ok, true);
    const reloaded2 = new SplitTunnelStore(storage);
    reloaded2.setServiceGroupsDocument(rpm.getServiceGroups());
    const finalRes = reloaded2.resolveEffectiveSplitConfig(SELF_BUNDLE);
    assert.deepEqual(finalRes.enabledServiceIds, []);
    assert.deepEqual(finalRes.effectiveServiceIds, []);
    assert.equal(reloaded2.getAppExceptions().length, 0);
    const compiled = compileSingBoxForResolution(rpm, finalRes);
    assert.equal(findInlineRuleSet(compiled, 'lf-services-proxy'), null);
  });

  test('4.2 Manual direct conflict (facebook.com direct + Facebook force_vpn): respects user_direct_exception priority & presenter reports partial conflict', () => {
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { RulePackManager } = RulePackManagerMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;
    const { SmartRoutingRules } = SmartRoutingRulesMod;

    const storage = new InMemoryStorageBackend();
    const rpm = new RulePackManager(storage, nodeSha256Hasher, '/sandbox/rules', loadRealRawfileBundle());
    const store = new SplitTunnelStore(storage);
    store.setServiceGroupsDocument(rpm.getServiceGroups());
    assert.equal(store.setRoutingPolicy('designated_only', SELF_BUNDLE).ok, true);

    // User manually pinned facebook.com to direct, then also toggles Facebook -> force_vpn
    assert.equal(store.addUserDomainException('facebook.com', 'direct', SELF_BUNDLE).ok, true);
    assert.equal(store.setAppException('cand_017_facebook', 'force_vpn', SELF_BUNDLE).ok, true);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);
    const res = store.resolveEffectiveSplitConfig(SELF_BUNDLE);

    // Routing engine: facebook.com MUST stay direct (priority 1 > priority 4), fbcdn.net goes proxy
    const sel = {
      routingPolicy: res.routingPolicy,
      enabledServiceIds: res.effectiveServiceIds,
      userDirectDomains: res.userDirectDomains,
      userProxyDomains: res.userProxyDomains,
      enableIpv6Rules: true
    };
    const fbMain = SmartRoutingRules.evaluateTarget('www.facebook.com', sel, rpm.getServiceGroups(), rpm.getCnFullDomains(), rpm.getCnDomainSuffixes(), rpm.getCnIpCidrs());
    assert.equal(fbMain.outbound, 'direct');
    assert.equal(fbMain.dnsServer, 'dns-direct');
    assert.equal(fbMain.priorityLayer, 'user_direct_exception');

    const fbCdn = SmartRoutingRules.evaluateTarget('scontent.fbcdn.net', sel, rpm.getServiceGroups(), rpm.getCnFullDomains(), rpm.getCnDomainSuffixes(), rpm.getCnIpCidrs());
    assert.equal(fbCdn.outbound, 'proxy');
    assert.equal(fbCdn.dnsServer, 'dns-remote');
    assert.equal(fbCdn.priorityLayer, 'designated_service');

    // Audit & presenter MUST report conflict honestly (NOT full success!)
    const fbAudit = res.twoLayerAudit.items.find((i) => i.stableId === 'cand_017_facebook');
    assert.ok(fbAudit !== undefined);
    assert.equal(fbAudit.effectiveStatus, 'partial_overridden_by_user_direct');

    const hit = store.searchCatalogApps('Facebook', 'all')[0];
    const plan = SplitPlainLanguagePresenter.evaluateAppOptionPlan(hit, 'force_vpn', res, store.getAllApps(), rpm.getServiceGroups(), null);
    assert.equal(plan.hasConflict, true);
    assert.ok(plan.conflictingDomainsText.includes('facebook.com'));
    assert.ok(plan.statusNotice.includes('部分网站') || plan.statusNotice.includes('手动直连'));
  });

  test('4.3 BYPASS_LIST excluding Huawei Browser NEVER claims effective website rule for X or Facebook', () => {
    const { SplitTunnelMode } = ProbeModelsMod;
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { RulePackManager } = RulePackManagerMod;
    const { SplitTunnelStore } = SplitTunnelStoreMod;

    const storage = new InMemoryStorageBackend();
    const rpm = new RulePackManager(storage, nodeSha256Hasher, '/sandbox/rules', loadRealRawfileBundle());
    const store = new SplitTunnelStore(storage);
    store.setServiceGroupsDocument(rpm.getServiceGroups());

    // Switch to BYPASS_LIST (excluding Huawei Browser!)
    store.setMode(SplitTunnelMode.BYPASS_LIST, true, SELF_BUNDLE);
    assert.equal(store.setAppException('cand_016_x', 'force_vpn', SELF_BUNDLE).ok, true);
    store.setScopeExpansionConfirmed(true, SELF_BUNDLE);

    const res = store.resolveEffectiveSplitConfig(SELF_BUNDLE);
    const xAudit = res.twoLayerAudit.items.find((i) => i.stableId === 'cand_016_x');
    assert.ok(xAudit !== undefined);
    assert.notEqual(xAudit.effectiveStatus, 'effective_service_rule_shared_container');
    assert.equal(xAudit.effectiveStatus, 'partial_web_carriers_excluded_in_bypass');
    assert.equal(xAudit.effective, false);
    assert.equal(xAudit.partialEffective, true);
  });

  test('4.4 Legacy r1 saved store + rule-pack upgrade from r1 to r2 NEVER silently expands scope or auto-enables new services', () => {
    const { SplitTunnelMode } = ProbeModelsMod;
    const { InMemoryStorageBackend } = FileStorageBackendMod;
    const { RulePackManager } = RulePackManagerMod;
    const { SplitTunnelStore, DEFAULT_CONSERVATIVE_BUNDLE } = SplitTunnelStoreMod;

    const storage = new InMemoryStorageBackend();
    // Simulate a legacy v1 user who only had browser-only default (or WhatsApp + ChatGPT) before v2026.12.18-r2
    const legacyDoc = {
      schemaVersion: 2,
      mode: SplitTunnelMode.ALLOW_LIST,
      selectedBundles: [DEFAULT_CONSERVATIVE_BUNDLE],
      favoriteIds: [],
      presetBundleOverrides: [],
      manualApps: [],
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: [],
      userDirectDomains: [],
      userProxyDomains: [],
      appExceptions: [],
      verifiedIdentityOverrides: [],
      localUserAliases: [],
      pendingAppNotes: [],
      confirmedScopeFingerprint: '',
      updatedAtMs: 1734480000000
    };
    storage.writeTextAtomic('linkflow_split_tunnel_v1', JSON.stringify(legacyDoc));

    // Load v2026.12.18-r2 rule pack
    const rpm = new RulePackManager(storage, nodeSha256Hasher, '/sandbox/rules', loadRealRawfileBundle());
    assert.equal(rpm.getStatus().activeVersion, '2026.12.18-r3');
    assert.equal(rpm.getStatus().stats.serviceItemCount, 55);

    const store = new SplitTunnelStore(storage);
    store.setServiceGroupsDocument(rpm.getServiceGroups());
    const res = store.resolveEffectiveSplitConfig(SELF_BUNDLE);

    // Zero silent scope expansion: still browser-only, 0 enabled services, no confirmation trap
    assert.equal(res.valid, true);
    assert.equal(res.mode, SplitTunnelMode.ALLOW_LIST);
    assert.deepEqual(res.trustedApplications, [DEFAULT_CONSERVATIVE_BUNDLE]);
    assert.deepEqual(res.enabledServiceIds, []);
    assert.deepEqual(res.effectiveServiceIds, []);
    assert.equal(res.isExpandedBeyondConservativeDefault, false);
    assert.equal(res.requiresScopeConfirmation, false);
  });
});

describe('5. UI Simplicity, Quick Shortcuts / More Apps Entry & Zero Forbidden Jargon Across All 55 Services', () => {
  test('5.1 SplitTunnelTabView exposes quick shortcuts +「更多应用」via same editor, zero 6-category wall, zero package inputs, zero jargon', () => {
    const { SmartRoutingRules } = SmartRoutingRulesMod;
    const { SplitPlainLanguagePresenter } = SplitPlainLanguagePresenterMod;

    // Every single one of the 55 built-in service titles resolved by presenter MUST be jargon-free
    const builtinDoc = SmartRoutingRules.createBuiltinServiceGroups();
    assert.equal(builtinDoc.packVersion, '2026.12.18-r3');
    let totalServices = 0;
    for (const grp of builtinDoc.groups) {
      for (const svc of grp.services) {
        totalServices += 1;
        const plainTitle = SplitPlainLanguagePresenter.resolveServiceTitle(svc.id, builtinDoc);
        assert.ok(plainTitle.length > 0);
        assert.equal(
          SplitPlainLanguagePresenter.findForbiddenJargon(plainTitle),
          '',
          `Forbidden jargon in resolveServiceTitle("${svc.id}"): "${plainTitle}"`
        );
      }
    }
    assert.equal(totalServices, 55);

    // Static UI structure checks on SplitTunnelTabView.ets
    const uiSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'SplitTunnelTabView.ets'), 'utf8');
    assert.ok(uiSrc.includes('quickShortcutApps'), 'SplitTunnelTabView missing quickShortcutApps prop');
    assert.ok(uiSrc.includes('moreCommonApps'), 'SplitTunnelTabView missing moreCommonApps prop');
    assert.ok(uiSrc.includes('更多应用'), 'SplitTunnelTabView missing 「更多应用」 collapsible entry');
    assert.ok(uiSrc.includes('this.buildPlainAppOptionCard(entry)'), 'Quick shortcuts and 更多应用 must reuse buildPlainAppOptionCard');
    assert.equal(uiSrc.includes('ForEach(this.categories'), false, '6-category card wall must remain removed');
    assert.equal(uiSrc.includes('onToggleCategory'), false, 'Category toggle must remain removed');
    assert.equal(uiSrc.includes('onAddManualApp'), false, 'Manual package-name input must remain removed');
  });
});
