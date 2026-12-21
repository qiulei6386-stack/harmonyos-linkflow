import assert from 'node:assert/strict';
import fs from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import os from 'node:os';
import path from 'node:path';
import { describe, test, before, after } from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

function transpileRelFile(relPath, outDir) {
  const srcPath = path.join(ETS_ROOT, relPath);
  const src = fs.readFileSync(srcPath, 'utf8');
  let jsCode = stripTypeScriptTypes(src, { mode: 'transform' });
  jsCode = jsCode.replace(/(from\s+['"])(\.[^'"]+)(['"])/g, (_m, p1, spec, p3) => {
    if (spec.endsWith('.mjs') || spec.endsWith('.js')) {
      return `${p1}${spec}${p3}`;
    }
    return `${p1}${spec}.mjs${p3}`;
  });
  const dstPath = path.join(outDir, relPath.replace(/\.ets$/, '.mjs'));
  fs.mkdirSync(path.dirname(dstPath), { recursive: true });
  fs.writeFileSync(dstPath, jsCode, 'utf8');
  return dstPath;
}

describe('Airport Subscriptions (Clash YAML / sing-box JSON / SIP008 / Base64 / All Protocols) & Native QR Scan', () => {
  let tmpDir;
  let AirportParserMod;
  let ProfileImportParserMod;
  let ProfileConfigManagerMod;
  let ProfileStoreMod;
  let VaultMod;
  let StorageMod;

  before(async () => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-airport-qr-'));
    transpileRelFile('common/ProbeModels.ets', tmpDir);
    transpileRelFile('common/Sanitizer.ets', tmpDir);
    transpileRelFile('common/VpnConfigRules.ets', tmpDir);
    transpileRelFile('common/SplitScopeFingerprint.ets', tmpDir);
    transpileRelFile('core/SmartRoutingRules.ets', tmpDir);
    transpileRelFile('core/MiniBoxRoutingCompiler.ets', tmpDir);
    const cfgPath = transpileRelFile('core/ProfileConfigManager.ets', tmpDir);
    const airportPath = transpileRelFile('core/AirportSubscriptionParser.ets', tmpDir);
    const importPath = transpileRelFile('core/ProfileImportParser.ets', tmpDir);
    const storagePath = transpileRelFile('core/FileStorageBackend.ets', tmpDir);
    const vaultPath = transpileRelFile('core/SecureCredentialVault.ets', tmpDir);
    const storePath = transpileRelFile('core/ProfileStore.ets', tmpDir);

    ProfileConfigManagerMod = await import(pathToFileURL(cfgPath).href);
    AirportParserMod = await import(pathToFileURL(airportPath).href);
    ProfileImportParserMod = await import(pathToFileURL(importPath).href);
    StorageMod = await import(pathToFileURL(storagePath).href);
    VaultMod = await import(pathToFileURL(vaultPath).href);
    ProfileStoreMod = await import(pathToFileURL(storePath).href);
  });

  after(() => {
    if (tmpDir && fs.existsSync(tmpDir)) {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  test('1. Clash / Mihomo YAML (block + inline flow-map) parses all 7 protocols, skips SSR & loopback banners, and compiles to valid sing-box v1.14.9 JSON', () => {
    const { ProfileImportParser } = ProfileImportParserMod;
    const { ProfileConfigManager } = ProfileConfigManagerMod;

    const clashYaml = `
port: 7890
allow-lan: false
proxies: # airport feed
  - name: "剩余流量：88.5 GB"
    type: ss
    server: 127.0.0.1
    port: 8388
    cipher: aes-256-gcm
    password: bannerDummyPassword
  - name: "🇭🇰 香港 01 VMess WS"
    type: vmess
    server: hk01.airport.example.invalid
    port: 443
    uuid: 11111111-1111-4111-8111-111111111111
    alterId: 0
    cipher: auto
    tls: true
    servername: cdn-hk.airport.example.invalid
    client-fingerprint: chrome
    alpn:
      - http/1.1
    network: ws
    ws-opts:
      path: /vmess-ws?ed=2048
      headers:
        Host: cdn-hk.airport.example.invalid
  - name: "🇯🇵 东京 02 REALITY gRPC"
    type: vless
    server: jp02.airport.example.invalid
    port: 443
    uuid: 22222222-2222-4222-8222-222222222222
    tls: true
    servername: www.microsoft.com
    client-fingerprint: firefox
    network: grpc
    grpc-opts:
      grpc-service-name: jpGrpcSvc
    reality-opts:
      public-key: AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
      short-id: 1a2b3c4d
  - { name: "🇸🇬 新加坡 03 Trojan WS", type: trojan, server: sg03.airport.example.invalid, port: 443, password: "trojanPassSecret03", sni: "sg.cdn.example.invalid", skip-cert-verify: true, network: ws, ws-opts: { path: "/tr-ws", headers: { Host: "sg.cdn.example.invalid" } } }
  - { name: "🇺🇸 美国 04 SS 2022 OBFS", type: ss, server: us04.airport.example.invalid, port: 8388, cipher: "2022-blake3-aes-128-gcm", password: "${Buffer.alloc(16, 0x41).toString('base64')}", plugin: "obfs", plugin-opts: { mode: "http", host: "bing.com" } }
  - name: "🇹🇼 台湾 05 HY2 Salamander"
    type: hysteria2
    server: tw05.airport.example.invalid
    port: 443
    password: hy2PasswordSecret05
    sni: tw05.airport.example.invalid
    obfs: salamander
    obfs-password: salamanderObfsSecret
    up: 50 Mbps
    down: 200 Mbps
  - { name: "🇰🇷 首尔 06 TUIC v5", type: tuic, server: kr06.airport.example.invalid, port: 443, uuid: "33333333-3333-4333-8333-333333333333", password: "tuicPassSecret06", sni: "kr06.airport.example.invalid", congestion-controller: "bbr", udp-relay-mode: "native", reduce-rtt: true, alpn: [h3] }
  - name: "🇩🇪 法兰克福 07 AnyTLS"
    type: anytls
    server: de07.airport.example.invalid
    port: 443
    password: anyTlsSecretPassword07
    sni: de07.airport.example.invalid
    client-fingerprint: chrome
    alpn: [h2, http/1.1]
  - name: "旧版 SSR 节点"
    type: ssr
    server: legacy.example.invalid
    port: 8388
    cipher: aes-256-cfb
    password: legacySsrPassword
proxy-groups:
  - name: Proxy
    type: select
`;

    assert.equal(ProfileImportParser.classifyUniversalInput(clashYaml), 'clash_yaml_subscription');
    const preview = ProfileImportParser.parseUniversalInput(clashYaml);
    assert.equal(preview.valid, true);
    assert.equal(preview.detectedKind, 'clash_yaml_subscription');
    assert.equal(preview.candidates.length, 7, 'All 7 modern protocols must parse cleanly');
    assert.equal(preview.invalidCount, 2, 'Loopback banner node + legacy SSR must be skipped');
    assert.ok(preview.warnings.some((w) => w.includes('insecure')), 'Should warn about skip-cert-verify node');

    const byProto = new Map(preview.candidates.map((c) => [c.profile.protocol, c]));
    assert.equal(byProto.get('vmess').regionTag, '香港');
    assert.equal(byProto.get('vless').regionTag, '日本');
    assert.equal(byProto.get('trojan').regionTag, '新加坡');
    assert.equal(byProto.get('shadowsocks').regionTag, '美国');
    assert.equal(byProto.get('hysteria2').regionTag, '台湾');
    assert.equal(byProto.get('tuic').regionTag, '韩国');
    assert.equal(byProto.get('anytls').regionTag, '德国');

    // Compile every candidate into sing-box v1.14.9 JSON and inspect outbound schema
    const defaultDns = ProfileConfigManager.createDefaultDnsPolicy();
    const defaultTun = ProfileConfigManager.createDefaultTunRuntimeConfig();
    for (const cand of preview.candidates) {
      const built = ProfileConfigManager.buildSingBoxConfig(cand.profile, defaultDns, defaultTun);
      assert.equal(built.valid, true, `sing-box config failed for ${cand.displayName}: ${built.validation.errors.join(', ')}`);
      const cfg = JSON.parse(built.configJson);
      const ob = cfg.outbounds.find((o) => o.tag === 'proxy');
      assert.ok(ob, `Missing proxy outbound for ${cand.displayName}`);

      if (cand.profile.protocol === 'vmess') {
        assert.equal(ob.type, 'vmess');
        assert.equal(ob.transport.type, 'ws');
        assert.equal(ob.transport.path, '/vmess-ws');
        assert.equal(ob.transport.max_early_data, 2048);
        assert.equal(ob.transport.early_data_header_name, 'Sec-WebSocket-Protocol');
        assert.equal(ob.transport.headers.Host, 'cdn-hk.airport.example.invalid');
        assert.equal(ob.tls.utls.fingerprint, 'chrome');
      } else if (cand.profile.protocol === 'vless') {
        assert.equal(ob.type, 'vless');
        assert.equal(ob.tls.reality.enabled, true);
        assert.equal(ob.transport.type, 'grpc');
        assert.equal(ob.transport.service_name, 'jpGrpcSvc');
      } else if (cand.profile.protocol === 'trojan') {
        assert.equal(ob.type, 'trojan');
        assert.equal(ob.tls.insecure, true);
        assert.equal(ob.transport.type, 'ws');
        assert.equal(ob.transport.path, '/tr-ws');
      } else if (cand.profile.protocol === 'shadowsocks') {
        assert.equal(ob.type, 'shadowsocks');
        assert.equal(ob.method, '2022-blake3-aes-128-gcm');
        assert.equal(ob.plugin, 'obfs-local');
        assert.equal(ob.plugin_opts, 'obfs=http;obfs-host=bing.com');
      } else if (cand.profile.protocol === 'hysteria2') {
        assert.equal(ob.type, 'hysteria2');
        assert.equal(ob.obfs.type, 'salamander');
        assert.equal(ob.obfs.password, 'salamanderObfsSecret');
        assert.equal(ob.up_mbps, 50);
        assert.equal(ob.down_mbps, 200);
      } else if (cand.profile.protocol === 'tuic') {
        assert.equal(ob.type, 'tuic');
        assert.equal(ob.uuid, '33333333-3333-4333-8333-333333333333');
        assert.equal(ob.password, 'tuicPassSecret06');
        assert.equal(ob.congestion_control, 'bbr');
        assert.equal(ob.udp_relay_mode, 'native');
        assert.equal(ob.zero_rtt_handshake, true);
        assert.deepEqual(ob.tls.alpn, ['h3']);
      } else if (cand.profile.protocol === 'anytls') {
        assert.equal(ob.type, 'anytls');
        assert.equal(ob.password, 'anyTlsSecretPassword07');
        assert.deepEqual(ob.tls.alpn, ['h2', 'http/1.1']);
        assert.equal(ob.tls.utls.fingerprint, 'chrome');
      }
    }

    // Also verify Base64-wrapped Clash YAML decodes seamlessly
    const b64Yaml = Buffer.from(clashYaml, 'utf8').toString('base64');
    const b64Preview = ProfileImportParser.parseUniversalInput(b64Yaml);
    assert.equal(b64Preview.valid, true);
    assert.equal(b64Preview.decodedFromBase64, true);
    assert.equal(b64Preview.candidates.length, 7);
  });

  test('Shadowsocks 2022 rejects malformed credentials before import or startup and keeps legacy passwords intact', () => {
    const { ProfileConfigManager } = ProfileConfigManagerMod;
    const { ProfileImportParser } = ProfileImportParserMod;
    const key = (length) => Buffer.alloc(length, 0xab).toString('base64');
    const aes128 = '2022-blake3-aes-128-gcm';
    const aes256 = '2022-blake3-aes-256-gcm';
    const chacha = '2022-blake3-chacha20-poly1305';
    const profile = {
      ...ProfileConfigManager.createEmptyTemplateProfile(),
      protocol: 'shadowsocks', server: 'fixture.example.invalid', tlsEnabled: false
    };
    for (const [cipherMethod, credential, expected] of [
      [aes128, key(16), true], [aes128, key(17), false], [aes128, key(15), false],
      [aes128, key(16) + ':' + key(16), true], [aes128, key(16) + ':', false],
      [aes128, key(16).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', ''), false],
      [aes128, '!' + key(16).slice(1), false], [aes256, key(32), true],
      [aes256, key(32) + ':' + key(16), false], [chacha, key(32), true],
      [chacha, key(32) + ':' + key(32), false], ['aes-128-gcm', 'fixture-only', true]
    ]) {
      const node = { ...profile, cipherMethod, credential };
      const checked = ProfileConfigManager.validateProfile(node);
      assert.equal(checked.valid, expected);
      assert.ok(!checked.errors.join(' ').includes(credential));
      const compiled = ProfileConfigManager.buildSingBoxConfig(
        node, ProfileConfigManager.createDefaultDnsPolicy(), ProfileConfigManager.createDefaultTunRuntimeConfig()
      );
      assert.equal(compiled.valid, expected);
    }
    const malformed = JSON.stringify({ outbounds: [
      { type: 'shadowsocks', tag: 'invalid', server: profile.server, server_port: 443, method: aes128, password: key(17) }
    ] });
    const rejected = ProfileImportParser.parseUniversalInput(malformed);
    assert.equal(rejected.valid, false);
    assert.equal(rejected.candidates.length, 0);
    assert.ok(!JSON.stringify(rejected.errors).includes(key(17)));
  });

  test('2. sing-box JSON and SIP008 JSON subscriptions parse cleanly and ignore meta outbounds', () => {
    const { ProfileImportParser } = ProfileImportParserMod;

    const singboxJson = JSON.stringify({
      outbounds: [
        { type: 'selector', tag: 'proxy', outbounds: ['HK AnyTLS', 'US HY2'] },
        { type: 'urltest', tag: 'auto', outbounds: ['HK AnyTLS'] },
        { type: 'direct', tag: 'direct' },
        { type: 'block', tag: 'block' },
        {
          type: 'anytls',
          tag: 'HK AnyTLS',
          server: 'hk-sb.example.invalid',
          server_port: 443,
          password: 'sbAnyTlsPassword',
          tls: { enabled: true, server_name: 'hk-sb.example.invalid', alpn: ['h2'], utls: { enabled: true, fingerprint: 'chrome' } }
        },
        {
          type: 'vless',
          tag: 'JP HTTPUpgrade',
          server: 'jp-sb.example.invalid',
          server_port: 443,
          uuid: '44444444-4444-4444-8444-444444444444',
          tls: { enabled: true, server_name: 'jp-sb.example.invalid' },
          transport: { type: 'httpupgrade', path: '/up', host: 'cdn-jp.example.invalid' }
        }
      ]
    });

    assert.equal(ProfileImportParser.classifyUniversalInput(singboxJson), 'singbox_json_subscription');
    const sbRes = ProfileImportParser.parseUniversalInput(singboxJson);
    assert.equal(sbRes.valid, true);
    assert.equal(sbRes.candidates.length, 2);
    assert.equal(sbRes.candidates[0].profile.protocol, 'anytls');
    assert.equal(sbRes.candidates[1].profile.transport.type, 'httpupgrade');

    const sip008Json = JSON.stringify({
      version: 1,
      servers: [
        {
          remarks: 'UK SIP008 SS',
          server: 'uk-ss.example.invalid',
          server_port: 8388,
          password: 'sip008PasswordSecret',
          method: 'chacha20-ietf-poly1305',
          plugin: 'simple-obfs',
          plugin_opts: 'obfs=tls;obfs-host=uk.example.invalid'
        }
      ]
    });
    assert.equal(ProfileImportParser.classifyUniversalInput(sip008Json), 'sip008_json_subscription');
    const sipRes = ProfileImportParser.parseUniversalInput(sip008Json);
    assert.equal(sipRes.valid, true);
    assert.equal(sipRes.candidates.length, 1);
    assert.equal(sipRes.candidates[0].regionTag, '英国');
    assert.equal(sipRes.candidates[0].profile.ssPlugin.plugin, 'obfs-local');
  });

  test('3. All mainstream airport URI schemes (VMess JSON & Shadowrocket, VLESS WS/gRPC/HTTPUpgrade, Trojan WS, SS plugin, HY2 obfs, TUIC, AnyTLS) parse and SSR fails cleanly', () => {
    const { ProfileImportParser } = ProfileImportParserMod;
    const { ProfileConfigManager } = ProfileConfigManagerMod;

    const vmessJsonB64 = Buffer.from(JSON.stringify({
      v: '2',
      ps: '香港 VMess JSON',
      add: 'vmess.example.invalid',
      port: '443',
      id: '55555555-5555-4555-8555-555555555555',
      aid: '0',
      scy: 'auto',
      net: 'ws',
      host: 'ws.vmess.example.invalid',
      path: '/vm?ed=2048',
      tls: 'tls',
      sni: 'ws.vmess.example.invalid',
      fp: 'chrome'
    }), 'utf8').toString('base64');

    const srVmessAuth = Buffer.from('auto:66666666-6666-4666-8666-666666666666@sr-vmess.example.invalid:443', 'utf8').toString('base64');
    const ssUserInfo = Buffer.from('aes-256-gcm:ssPluginPass', 'utf8').toString('base64');

    const uris = [
      `vmess://${vmessJsonB64}`,
      `vmess://${srVmessAuth}?remarks=SG%20SR%20VMess&obfs=websocket&path=%2Fws&obfsParam=sr.cdn.example.invalid&tls=1`,
      `vless://77777777-7777-4777-8777-777777777777@vless-ws.example.invalid:443?security=tls&type=ws&path=%2Fvl%3Fed%3D2048&host=cdn.vl.example.invalid&sni=cdn.vl.example.invalid&fp=chrome#JP%20VLESS%20WS`,
      `vless://88888888-8888-4888-8888-888888888888@vless-grpc.example.invalid:443?security=reality&type=grpc&serviceName=myGrpc&pbk=BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB&sid=abcd&sni=www.cloudflare.com&fp=chrome#US%20REALITY%20gRPC`,
      `trojan://trWsPass99@trojan-ws.example.invalid:443?type=ws&path=%2Ftr&host=tr.cdn.example.invalid&sni=tr.cdn.example.invalid&allowInsecure=1#TW%20Trojan%20WS`,
      `ss://${ssUserInfo}@ss-obfs.example.invalid:8388?plugin=obfs-local%3Bobfs%3Dhttp%3Bobfs-host%3Dcdn.ss.example.invalid#KR%20SS%20OBFS`,
      `hy2://hy2Pass99@hy2-obfs.example.invalid:443?sni=hy2-obfs.example.invalid&obfs=salamander&obfs-password=salPass99&upmbps=100&downmbps=300#HK%20HY2`,
      `tuic://99999999-9999-4999-8999-999999999999:tuicPass99@tuic-node.example.invalid:443?sni=tuic-node.example.invalid&congestion_control=bbr&udp_relay_mode=native&reduce_rtt=1&alpn=h3#DE%20TUIC`,
      `anytls://anyTlsPass99@anytls-node.example.invalid:443?sni=anytls-node.example.invalid&fp=chrome&alpn=h2,http/1.1#UK%20AnyTLS`
    ];

    const defaultDns = ProfileConfigManager.createDefaultDnsPolicy();
    const defaultTun = ProfileConfigManager.createDefaultTunRuntimeConfig();
    for (const uri of uris) {
      const res = ProfileImportParser.parseUniversalInput(uri);
      assert.equal(res.valid, true, `Expected URI to parse: ${uri.slice(0, 24)} -> ${res.errors.join(', ')}`);
      assert.equal(res.candidates.length, 1);
      const built = ProfileConfigManager.buildSingBoxConfig(res.candidates[0].profile, defaultDns, defaultTun);
      assert.equal(built.valid, true, `sing-box config failed for URI ${uri.slice(0, 24)}: ${built.validation.errors.join(', ')}`);
    }

    // Legacy SSR gives a clear human explanation
    const ssrRes = ProfileImportParser.parseUniversalInput('ssr://MTI3LjAuMC4xOjgzODg6b3JpZ2luOmFlcy0yNTYtY2ZiOnBsYWluOmRHVnpkQS8=');
    assert.equal(ssrRes.valid, false);
    assert.ok(ssrRes.failureReasons[0].includes('ssr://'));
  });

  test('4. QR code deep-link unwrapping (sub://, clash://, clashmeta://, mihomo://, sing-box://, hiddify://) never auto-fetches and blocks nested HTTP', () => {
    const { ProfileImportParser } = ProfileImportParserMod;

    const targetHttps = 'https://airport.example.invalid/api/v1/client/subscribe?token=secretSubTok123';
    const subQr = `sub://${Buffer.from(targetHttps, 'utf8').toString('base64url')}#${encodeURIComponent('主力机场')}`;
    const clashQr = `clash://install-config?url=${encodeURIComponent(targetHttps)}&name=${encodeURIComponent('高速机场')}`;
    const singboxQr = `sing-box://import-remote-profile?url=${encodeURIComponent(targetHttps)}#${encodeURIComponent('SingBox机场')}`;
    const hiddifyQr = `hiddify://import/${targetHttps}#${encodeURIComponent('Hiddify机场')}`;

    for (const [qr, expectedName] of [
      [subQr, '主力机场'],
      [clashQr, '高速机场'],
      [singboxQr, 'SingBox机场'],
      [hiddifyQr, 'Hiddify机场']
    ]) {
      assert.equal(ProfileImportParser.classifyUniversalInput(qr), 'https_subscription');
      const res = ProfileImportParser.parseQrScanInput(qr);
      assert.equal(res.requiresExplicitFetch, true, 'QR scan MUST NEVER auto-fetch HTTPS subscription');
      assert.equal(res.normalizedHttpsUrl, targetHttps);
      assert.equal(res.suggestedSubName, expectedName);
      assert.equal(res.valid, false);
      assert.ok(!res.warnings.join(' ').includes('secretSubTok123'), 'Must never leak token in preview warnings');
    }

    // Nested plaintext HTTP inside QR deep links MUST be rejected fail-closed
    const httpSubQr = `sub://${Buffer.from('http://plain.airport.example.invalid/sub?token=plainTok', 'utf8').toString('base64')}`;
    const httpClashQr = `clash://install-config?url=${encodeURIComponent('http://plain.airport.example.invalid/sub?token=plainTok')}`;
    const httpHiddifyQr = 'hiddify://import/http://plain.airport.example.invalid/sub?token=plainTok';
    for (const badQr of [httpSubQr, httpClashQr, httpHiddifyQr]) {
      assert.equal(ProfileImportParser.classifyUniversalInput(badQr), 'http_rejected');
      const res = ProfileImportParser.parseQrScanInput(badQr);
      assert.equal(res.valid, false);
      assert.equal(res.requiresExplicitFetch, false);
      assert.ok(res.errors.join(' ').includes('HTTP'));
      assert.ok(!res.errors.join(' ').includes('plainTok'), 'Must not leak query token in rejection message');
    }
  });

  test('5. Airport HTTP response headers & ProfileStore+Vault cold reload preserve all 7 protocol secrets without leaking to JSON', () => {
    const { AirportSubscriptionParser } = AirportParserMod;
    const { ProfileImportParser } = ProfileImportParserMod;
    const { ProfileConfigManager } = ProfileConfigManagerMod;
    const { InMemoryStorageBackend } = StorageMod;
    const { SecureCredentialVault, InMemoryCredentialVaultBackend } = VaultMod;
    const { ProfileStore } = ProfileStoreMod;

    // 5a. Airport response headers (case-insensitive string & array values)
    const rawRespHeaders = JSON.stringify({
      'Content-Type': 'text/yaml; charset=utf-8',
      'Subscription-Userinfo': 'upload=1073741824; download=2147483648; total=107374182400; expire=1798761600',
      'Profile-Title': [`base64:${Buffer.from('极速云机场', 'utf8').toString('base64')}`],
      'Content-Disposition': "attachment; filename*=UTF-8''backup_title.yaml"
    });
    const uiVal = AirportSubscriptionParser.extractHeaderValueFromJson(rawRespHeaders, 'subscription-userinfo');
    const quota = AirportSubscriptionParser.parseSubscriptionUserinfo(uiVal);
    assert.ok(quota !== null);
    assert.equal(quota.uploadBytes, 1073741824);
    assert.equal(quota.downloadBytes, 2147483648);
    assert.equal(quota.totalBytes, 107374182400);
    assert.equal(quota.expireAtSec, 1798761600);

    const ptVal = AirportSubscriptionParser.extractHeaderValueFromJson(rawRespHeaders, 'profile-title');
    const cdVal = AirportSubscriptionParser.extractHeaderValueFromJson(rawRespHeaders, 'content-disposition');
    const parsedTitle = AirportSubscriptionParser.parseSubscriptionTitleFromHeaders(
      ptVal,
      cdVal,
      ProfileImportParser.decodeBase64ToUtf8
    );
    assert.equal(parsedTitle, '极速云机场');

    // Content-Disposition fallback when Profile-Title is empty
    const cdFallbackTitle = AirportSubscriptionParser.parseSubscriptionTitleFromHeaders(
      '',
      "attachment; filename*=UTF-8''%E6%B5%8B%E8%AF%95%E6%9C%BA%E5%9C%BA.yaml",
      ProfileImportParser.decodeBase64ToUtf8
    );
    assert.equal(cdFallbackTitle, '测试机场');

    // 5b. Store multi-protocol airport subscription in ProfileStore + Vault and cold reload
    const mixedAirportSub = [
      `vless://aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa@v1.airport.invalid:443?security=tls&type=ws&path=%2Fsecret-ws-path%3Fed%3D2048&host=secret.ws.host.invalid&sni=secret.ws.host.invalid#HK%20WS`,
      `hy2://hy2SecretVaultPass@h2.airport.invalid:443?sni=h2.airport.invalid&obfs=salamander&obfs-password=salamanderSecretVault#JP%20HY2`,
      `tuic://bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb:tuicSecretVaultPass@t3.airport.invalid:443?sni=t3.airport.invalid&alpn=h3&reduce_rtt=1#SG%20TUIC`,
      `ss://${Buffer.from('aes-256-gcm:ssSecretVaultPass', 'utf8').toString('base64')}@s4.airport.invalid:8388?plugin=obfs-local%3Bobfs%3Dhttp%3Bobfs-host%3Dsecret.obfs.invalid#US%20SS`,
      `anytls://anyTlsSecretVaultPass@a5.airport.invalid:443?sni=a5.airport.invalid&fp=chrome#DE%20AnyTLS`
    ].join('\n');

    const parsed = ProfileImportParser.parseImportContent(mixedAirportSub, 'https_subscription');
    assert.equal(parsed.valid, true);
    assert.equal(parsed.candidates.length, 5);

    const storage = new InMemoryStorageBackend();
    const vaultBackend = new InMemoryCredentialVaultBackend();
    const vault = new SecureCredentialVault(vaultBackend);
    const store1 = new ProfileStore(storage, vault);
    store1.reload();

    const commitRes = store1.commitSubscriptionImport(
      parsedTitle,
      'https://sub.airport.invalid/feed?token=vaultSubToken999',
      true,
      parsed.candidates,
      undefined,
      quota
    );
    assert.equal(commitRes.ok, true);
    assert.equal(commitRes.importedCount, 5);

    // Ensure ZERO secrets or sensitive transport paths/hosts leak into plaintext JSON index!
    const rawIndexJson = storage.readText('linkflow_profiles_v1.json') || '';
    for (const secret of [
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      'hy2SecretVaultPass',
      'salamanderSecretVault',
      'tuicSecretVaultPass',
      'ssSecretVaultPass',
      'anyTlsSecretVaultPass',
      'secret-ws-path',
      'secret.ws.host.invalid',
      'secret.obfs.invalid',
      'vaultSubToken999'
    ]) {
      assert.ok(!rawIndexJson.includes(secret), `Plaintext profile index must NEVER contain secret: ${secret}`);
    }

    // Cold reload from scratch and verify all 5 profiles reconstruct identical valid sing-box configs + quota
    const store2 = new ProfileStore(storage, new SecureCredentialVault(vaultBackend));
    store2.reload();
    const subs = store2.listSubscriptions();
    assert.equal(subs.length, 1);
    assert.equal(subs[0].name, '极速云机场');
    assert.equal(subs[0].totalBytes, 107374182400);
    assert.equal(subs[0].expireAtSec, 1798761600);

    const metas = store2.listProfiles('', 'name', false);
    assert.equal(metas.length, 5);
    const defaultDns = ProfileConfigManager.createDefaultDnsPolicy();
    const defaultTun = ProfileConfigManager.createDefaultTunRuntimeConfig();
    for (const meta of metas) {
      const resolved = store2.resolveProfileForConnect(meta.profileId);
      assert.equal(resolved.ok, true, `Cold reload resolve failed for ${meta.name}: ${resolved.errorMessage}`);
      const built = ProfileConfigManager.buildSingBoxConfig(resolved.profile, defaultDns, defaultTun);
      assert.equal(built.valid, true, `Cold reload sing-box build failed for ${meta.name}: ${built.validation.errors.join(', ')}`);
      const ob = JSON.parse(built.configJson).outbounds.find((o) => o.tag === 'proxy');
      if (meta.protocol === 'vless') {
        assert.equal(ob.transport.path, '/secret-ws-path');
        assert.equal(ob.transport.headers.Host, 'secret.ws.host.invalid');
      } else if (meta.protocol === 'hysteria2') {
        assert.equal(ob.obfs.password, 'salamanderSecretVault');
      } else if (meta.protocol === 'tuic') {
        assert.equal(ob.password, 'tuicSecretVaultPass');
      } else if (meta.protocol === 'shadowsocks') {
        assert.equal(ob.plugin_opts, 'obfs=http;obfs-host=secret.obfs.invalid');
      } else if (meta.protocol === 'anytls') {
        assert.equal(ob.password, 'anyTlsSecretVaultPass');
      }
    }
  });

  test('6. Native HarmonyOS ScanKit service, zero-CAMERA permission posture, SVG icon, and zero-jargon UI checks', () => {
    const qrSvcPath = path.join(ETS_ROOT, 'services', 'QrScanService.ets');
    const qrSvcSrc = fs.readFileSync(qrSvcPath, 'utf8');
    assert.ok(qrSvcSrc.includes("from '@kit.ScanKit'"), 'QrScanService must use official @kit.ScanKit');
    assert.ok(qrSvcSrc.includes('scanBarcode.startScanForResult'), 'QrScanService must use default UI startScanForResult');
    assert.ok(qrSvcSrc.includes('enableAlbum: true'), 'QrScanService must enable photo gallery QR scanning');
    assert.ok(qrSvcSrc.includes('1000500002'), 'QrScanService must handle user cancel error code 1000500002');
    assert.ok(qrSvcSrc.includes("canIUse('SystemCapability.Multimedia.Scan.ScanBarcode')"), 'QrScanService must check device capability');
    assert.ok(!qrSvcSrc.includes('hilog.') && !qrSvcSrc.includes('console.log'), 'QrScanService must never log scanned QR content');

    const moduleJsonPath = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'module.json5');
    const moduleJsonSrc = fs.readFileSync(moduleJsonPath, 'utf8');
    assert.ok(!moduleJsonSrc.includes('ohos.permission.CAMERA'), 'Default ScanKit UI must NOT declare extra CAMERA permission');

    const qrIconPath = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'resources', 'base', 'media', 'ic_qr_scan.svg');
    assert.ok(fs.existsSync(qrIconPath), 'ic_qr_scan.svg must exist');
    const qrIconSvg = fs.readFileSync(qrIconPath, 'utf8');
    assert.ok(qrIconSvg.includes('viewBox="0 0 24 24"'), 'ic_qr_scan.svg must align with 24x24 icon grid');

    const fetchSvcSrc = fs.readFileSync(path.join(ETS_ROOT, 'services', 'SubscriptionFetchService.ets'), 'utf8');
    assert.ok(fetchSvcSrc.includes('maxRedirects: 0'), 'Must keep redirect blocking');
    assert.ok(fetchSvcSrc.includes('usingCache: false'), 'Must disable HTTP cache');
    assert.ok(fetchSvcSrc.includes('subscription-userinfo'), 'Must extract Subscription-Userinfo header');
    assert.ok(fetchSvcSrc.includes('clash.meta'), 'User-Agent should be airport-compatible');

    const profilesUiSrc = fs.readFileSync(path.join(ETS_ROOT, 'ui', 'ProfilesTabView.ets'), 'utf8');
    assert.ok(profilesUiSrc.includes("$r('app.media.ic_qr_scan')"), 'ProfilesTabView must render local QR icon');
    assert.ok(profilesUiSrc.includes('onRequestQrScan'), 'ProfilesTabView must wire QR scan callback');
    assert.ok(profilesUiSrc.includes('parseQrScanInput'), 'ProfilesTabView must parse QR scans through safe preview');
    assert.ok(!profilesUiSrc.includes('pasteboard'), 'ProfilesTabView must never silently read clipboard');
  });
});
