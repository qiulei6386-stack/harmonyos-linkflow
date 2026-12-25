// mini-box: servers given by name, Shadowsocks, VMess, Hysteria2, TUIC and AnyTLS (12-22). The planner (ProfileConfigManager) decides
// which nodes mini-box may run and writes the document Go parseMini reads. The two checks are kept in step by one
// shared file: every node below, as the planner writes it, with the planner's own verdict, is stored in
// core/linkflow-singbox/pkg/engine/testdata/mini_nodes.json, and Go (mini_node_fixture_test.go) must reach the
// same verdict on the same bytes. This suite fails when the file no longer matches the planner; to rewrite it:
//   UPDATE_MINIBOX_FIXTURES=1 node --test tests/stage2/minibox_named_ss_vmess.test.mjs
// Synthetic names, addresses, keys and passwords only.
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');
const GO_ENGINE = path.join(REPO_ROOT, 'core', 'linkflow-singbox', 'pkg', 'engine');
const FIXTURE = path.join(GO_ENGINE, 'testdata', 'mini_nodes.json');

const UUID = '6f1e3c2a-9b4d-4e8f-a1c2-3d4e5f607182';
const KEY = Buffer.from(Array.from({ length: 32 }, (_v, i) => i + 1)).toString('base64url');
const key = (size) => Buffer.from(Array.from({ length: size }, (_v, i) => i)).toString('base64');
const NAME = 'node.example.test';
const DNS = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'tls', bypassPrivateCidrs: true };

let tmpDir = '';
let PCM;
let SRR;
let ProbeModels;

function transpile(rel, done) {
  if (done.has(rel)) return;
  done.add(rel);
  const code = stripTypeScriptTypes(fs.readFileSync(path.join(ETS_ROOT, `${rel}.ets`), 'utf8'), { mode: 'transform' })
    .replace(/from\s+(['"])(\.[^'"]+)\1/g, (_m, q, spec) => {
      transpile(path.posix.normalize(path.posix.join(path.posix.dirname(rel), spec)), done);
      return `from ${q}${spec}.mjs${q}`;
    });
  const out = path.join(tmpDir, `${rel}.mjs`);
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, code, 'utf8');
}

const base = (extra) => ({
  profileId: 'p_node', label: 'synthetic', server: '203.0.113.7', serverPort: 443, credential: 'synthetic-password',
  tlsEnabled: false, serverName: '', cipherMethod: '', alterId: 0, ...extra
});
const ws = (extra = {}) => ({ type: 'ws', path: '/', host: '', serviceName: '', ...extra });
const grpc = (serviceName = 'svc') => ({ type: 'grpc', path: '', host: '', serviceName });
const ss = (cipherMethod, extra = {}) => base({ protocol: 'shadowsocks', serverPort: 8388, cipherMethod, ...extra });
const vmess = (extra = {}) => base({ protocol: 'vmess', credential: UUID, ...extra });
const vmessTls = (extra = {}) => vmess({ tlsEnabled: true, serverName: 'tls.example.test', ...extra });
const trojan = (extra = {}) => base({ protocol: 'trojan', tlsEnabled: true, serverName: 'tls.example.test', ...extra });
const hy2 = (extra = {}, options = undefined) => base({ protocol: 'hysteria2', tlsEnabled: true, serverName: 'tls.example.test', ...extra, hysteria2: options });
const tuic = (extra = {}, options = {}) => base({
  protocol: 'tuic', credential: UUID, tlsEnabled: true, serverName: 'tls.example.test', ...extra,
  tuic: { password: 'synthetic-tuic', congestionControl: 'bbr', udpRelayMode: 'native', ...options }
});
const anytls = (extra = {}) => base({ protocol: 'anytls', tlsEnabled: true, serverName: 'tls.example.test', ...extra });
const vless = (extra = {}, reality = {}) => base({
  protocol: 'vless', credential: UUID, tlsEnabled: true, serverName: 'reality.example.test', ...extra,
  reality: { publicKey: KEY, shortId: '0123456789abcdef', fingerprint: 'chrome', flow: 'xtls-rprx-vision', ...reality }
});
const vlessTls = (extra = {}) => base({ protocol: 'vless', credential: UUID, tlsEnabled: true, serverName: 'tls.example.test', ...extra });

// Nodes mini-box runs, each also a node sing-box is given today.
const RUNS = {
  'trojan by address': trojan(),
  'trojan by name': trojan({ server: NAME }),
  'trojan by name, no server name of its own': trojan({ server: NAME, serverName: '' }),
  'trojan by an upper-case name': trojan({ server: 'Node.Example.TEST' }),
  'trojan by a name with digits': trojan({ server: '1.node-2.example.t3st' }),
  'vless by name': vless({ server: NAME }),
  'vless raw by name': vless({ server: NAME }, { flow: '' }),
  'vless over grpc in REALITY': vless({ server: NAME, transport: grpc() }, { flow: '' }),
  'vless over grpc in REALITY, a leftover ALPN list': vless({ alpn: ['h2'], transport: grpc() }, { flow: '' }),
  'vless tls': vlessTls(),
  'vless tls by name, no server name of its own': vlessTls({ server: NAME, serverName: '' }),
  'vless tls with vision': vlessTls({ flow: 'xtls-rprx-vision' }),
  'vless tls as subscriptions write it': vlessTls({ alpn: ['h2', 'http/1.1'], utlsFingerprint: 'Chrome', flow: 'xtls-rprx-vision' }),
  'vless tls with an ALPN list only': vlessTls({ alpn: ['http/1.1'] }),
  'vless over ws and tls': vlessTls({ transport: ws() }),
  'vless over ws and tls, everything set': vlessTls({ server: NAME, serverName: '', alpn: ['h2', 'http/1.1'], utlsFingerprint: 'chrome',
    transport: ws({ path: '/a%20b/ws', host: 'front.example.test', maxEarlyData: 2048, earlyDataHeaderName: 'X-Early' }) }),
  'vless over grpc': vlessTls({ transport: grpc() }),
  'vless over grpc, everything set': vlessTls({ server: NAME, alpn: ['h2'], utlsFingerprint: 'firefox', transport: grpc(' synthetic.Service_1-a ') }),
  'vless over grpc without a service name': vlessTls({ transport: grpc('') }),
  'shadowsocks aes-128-gcm': ss('aes-128-gcm'),
  'shadowsocks aes-192-gcm': ss('aes-192-gcm'),
  'shadowsocks aes-256-gcm by name': ss('aes-256-gcm', { server: NAME }),
  'shadowsocks chacha20': ss('chacha20-ietf-poly1305'),
  'shadowsocks xchacha20': ss('xchacha20-ietf-poly1305'),
  'shadowsocks password with a colon and non-ASCII letters': ss('aes-256-gcm', { credential: 'pä:ss 词' }),
  'shadowsocks with a leftover server name': ss('aes-256-gcm', { serverName: 'unused.example.test' }),
  'shadowsocks 2022 aes-128': ss('2022-blake3-aes-128-gcm', { credential: key(16) }),
  'shadowsocks 2022 aes-128, relay and user key': ss('2022-blake3-aes-128-gcm', { credential: `${key(16)}:${key(16)}` }),
  'shadowsocks 2022 aes-256': ss('2022-blake3-aes-256-gcm', { credential: key(32) }),
  'shadowsocks 2022 chacha20': ss('2022-blake3-chacha20-poly1305', { credential: key(32) }),
  'vmess, cipher left empty': vmess(),
  'vmess auto by name': vmess({ server: NAME, cipherMethod: 'auto' }),
  'vmess aes-128-gcm': vmess({ cipherMethod: 'aes-128-gcm' }),
  'vmess chacha20-poly1305': vmess({ cipherMethod: 'chacha20-poly1305' }),
  'vmess with a leftover server name, TLS off': vmess({ serverName: 'unused.example.test' }),
  'vmess tls': vmessTls(),
  'vmess tls by name, no server name of its own': vmessTls({ server: NAME, serverName: '' }),
  'vmess tls, cipher none': vmessTls({ cipherMethod: 'none' }),
  'vmess tls, cipher zero': vmessTls({ cipherMethod: 'zero' }),
  'hysteria2': hy2(),
  'hysteria2 by name, no server name of its own': hy2({ server: NAME, serverName: '' }),
  'hysteria2 salamander with bandwidth': hy2({}, { obfsType: 'salamander', obfsPassword: 'synthetic obfs', upMbps: 50, downMbps: 300 }),
  'hysteria2 with empty options': hy2({ alpn: ['h3'] }, { obfsType: '', obfsPassword: '', upMbps: 0, downMbps: 0 }),
  'tuic': tuic(),
  'tuic by name, options left empty': tuic({ server: NAME, serverName: '' }, { password: '', congestionControl: '', udpRelayMode: '' }),
  'tuic cubic over streams': tuic({ alpn: ['h3', 'spdy/3.1'] }, { congestionControl: 'cubic', udpRelayMode: 'quic' }),
  'tuic new_reno with 0-RTT allowed': tuic({}, { congestionControl: 'new_reno', zeroRttHandshake: true }),
  'anytls': anytls(),
  'anytls by name, no server name of its own': anytls({ server: NAME, serverName: '' }),
  'anytls as subscriptions write it': anytls({ server: NAME, alpn: ['h2', 'http/1.1'], utlsFingerprint: 'Chrome' }),
  'anytls with a firefox fingerprint': anytls({ utlsFingerprint: 'firefox' }),
  'anytls with an ALPN list only': anytls({ alpn: ['h2'] }),
  'trojan with a browser fingerprint': trojan({ server: NAME, utlsFingerprint: 'Chrome' }),
  'trojan as subscriptions write it': trojan({ alpn: ['h2', 'http/1.1'], utlsFingerprint: 'firefox' }),
  'trojan with an ALPN list only': trojan({ alpn: ['http/1.1'] }),
  'trojan over ws': trojan({ transport: ws() }),
  'trojan over ws, everything set': trojan({ server: NAME, serverName: '', alpn: ['h2', 'http/1.1'], utlsFingerprint: 'chrome',
    transport: ws({ path: '/a%20b/ws', host: 'front.example.test', maxEarlyData: 2048, earlyDataHeaderName: 'X-Early' }) }),
  'trojan over ws, path without a slash': trojan({ transport: ws({ path: ' ws ' }) }),
  'vmess with an ALPN override': vmessTls({ alpn: ['h2'] }),
  'vmess with a browser fingerprint': vmessTls({ utlsFingerprint: 'chrome' }),
  'vmess over ws': vmess({ transport: ws({ path: '', host: 'front.example.test:8080' }) }),
  'vmess over ws with early data': vmess({ server: NAME, transport: ws({ path: '/ws?a=b', maxEarlyData: 2560 }) }),
  'vmess over ws, leftovers of TLS': vmess({ alpn: ['h2'], utlsFingerprint: 'chrome', transport: ws({ maxEarlyData: 0, earlyDataHeaderName: 'unused' }) }),
  'vmess over ws and tls': vmessTls({ cipherMethod: 'none', utlsFingerprint: 'safari', alpn: ['h2'], transport: ws({ path: '/ws', host: 'front.example.test' }) })
};

// Refused by both sides on the document alone.
const REFUSED = {
  'server with one label': trojan({ server: 'localhost' }),
  'server with a numeric last label': trojan({ server: '203.0.113.300' }),
  'server with a trailing dot': trojan({ server: 'node.example.test.' }),
  'server with an underscore': ss('aes-256-gcm', { server: 'my_node.example.test' }),
  'server in another script': ss('aes-256-gcm', { server: '节点.example.test' }),
  'port 0': vmess({ serverPort: 0 }),
  'trojan by address without a server name': trojan({ serverName: '' }),
  'vless by name with an address as server name': vless({ server: NAME, serverName: '203.0.113.7' }),
  'vless over ws in REALITY': vless({ transport: ws() }, { flow: '' }),
  'vless over ws in REALITY with vision': vless({ transport: ws() }),
  'vless over grpc in REALITY with vision': vless({ transport: grpc() }),
  'vless tls by address without a server name': vlessTls({ serverName: '' }),
  'vless tls with an address as server name': vlessTls({ serverName: '203.0.113.7' }),
  'vless tls with a name for a UUID': vlessTls({ credential: 'user' }),
  'vless tls with an unknown fingerprint': vlessTls({ utlsFingerprint: 'golang' }),
  'vless tls with an unusable ALPN': vlessTls({ alpn: ['h 2'] }),
  'vless tls with another flow': vlessTls({ flow: 'xtls-rprx-direct' }),
  'vless over ws with vision': vlessTls({ flow: 'xtls-rprx-vision', transport: ws() }),
  'vless over ws, a space in the path': vlessTls({ transport: ws({ path: '/a b' }) }),
  'vless over grpc with vision': vlessTls({ flow: 'xtls-rprx-vision', transport: grpc() }),
  'vless over grpc, a slash in the name': vlessTls({ transport: grpc('a/b') }),
  'vless over grpc, an escape in the name': vlessTls({ transport: grpc('a%2Fb') }),
  'vless over grpc, a name in another script': vlessTls({ transport: grpc('服务') }),
  'vless over grpc, a name of 256 characters': vlessTls({ transport: grpc('a'.repeat(256)) }),
  'shadowsocks without a cipher': ss(''),
  'shadowsocks none': ss('none'),
  'shadowsocks stream cipher': ss('aes-256-cfb'),
  'shadowsocks cipher in upper case': ss('AES-256-GCM'),
  'shadowsocks without a password': ss('aes-256-gcm', { credential: ' ' }),
  'shadowsocks 2022 with a password': ss('2022-blake3-aes-128-gcm'),
  'shadowsocks 2022 with a key of the wrong size': ss('2022-blake3-aes-256-gcm', { credential: key(16) }),
  'shadowsocks 2022 chacha20 with two keys': ss('2022-blake3-chacha20-poly1305', { credential: `${key(32)}:${key(32)}` }),
  'shadowsocks 2022 with nine keys': ss('2022-blake3-aes-128-gcm', { credential: Array(9).fill(key(16)).join(':') }),
  'vmess with a name for a UUID': vmess({ credential: 'user' }),
  'vmess with the nil UUID': vmess({ credential: '00000000-0000-0000-0000-000000000000' }),
  'vmess none without TLS': vmess({ cipherMethod: 'none' }),
  'vmess zero without TLS': vmess({ cipherMethod: 'zero' }),
  'vmess legacy cipher': vmessTls({ cipherMethod: 'aes-128-cfb' }),
  'vmess tls by address without a server name': vmessTls({ serverName: '' }),
  'vmess tls with an address as server name': vmessTls({ serverName: '203.0.113.7' }),
  'hysteria2 by address without a server name': hy2({ serverName: '' }),
  'hysteria2 with an address as server name': hy2({ serverName: '203.0.113.7' }),
  'hysteria2 with an impossible bandwidth': hy2({}, { obfsType: '', obfsPassword: '', upMbps: 200000 }),
  'hysteria2 with a fraction of bandwidth': hy2({}, { obfsType: '', obfsPassword: '', downMbps: 1.5 }),
  'tuic with a name for a UUID': tuic({ credential: 'user' }),
  'tuic with the nil UUID': tuic({ credential: '00000000-0000-0000-0000-000000000000' }),
  'tuic by address without a server name': tuic({ serverName: '' }),
  'tuic with an unknown congestion control': tuic({}, { congestionControl: 'vegas' }),
  'tuic with an unknown relay mode': tuic({}, { udpRelayMode: 'udp' }),
  'tuic with an unusable ALPN': tuic({ alpn: ['h 3'] }),
  'tuic with five ALPN names': tuic({ alpn: ['a', 'b', 'c', 'd', 'h3'] }),
  'anytls by address without a server name': anytls({ serverName: '' }),
  'anytls with an address as server name': anytls({ serverName: '203.0.113.7' }),
  'anytls with an unknown fingerprint': anytls({ utlsFingerprint: 'golang' }),
  'anytls with an unusable ALPN': anytls({ alpn: ['h 2'] }),
  'anytls without a password': anytls({ credential: ' ' }),
  'an unknown protocol': trojan({ protocol: 'wireguard' }),
  'trojan with an unknown fingerprint': trojan({ utlsFingerprint: 'golang' }),
  'trojan with an unusable ALPN': trojan({ alpn: ['h 2'] }),
  'trojan with a fingerprint and an address as server name': trojan({ serverName: '203.0.113.7', utlsFingerprint: 'chrome' }),
  'trojan over ws, a space in the path': trojan({ transport: ws({ path: '/a b' }) }),
  'trojan over ws, a broken escape in the path': trojan({ transport: ws({ path: '/%zz' }) }),
  'trojan over ws, a path in another script': trojan({ transport: ws({ path: '/路径' }) }),
  'trojan over ws, a path of 1025 characters': trojan({ transport: ws({ path: `/${'a'.repeat(1024)}` }) }),
  'trojan over ws, a path in the Host': trojan({ transport: ws({ host: 'front.example.test/x' }) }),
  'vmess over ws, too much early data': vmess({ transport: ws({ maxEarlyData: 70000 }) }),
  'vmess over ws, a fraction of early data': vmess({ transport: ws({ maxEarlyData: 1.5 }) }),
  'vmess over ws, early data in an unusable header': vmess({ transport: ws({ maxEarlyData: 64, earlyDataHeaderName: 'X Early' }) }),
  'vmess over ws in the clear': vmess({ cipherMethod: 'none', transport: ws() }),
  'vmess tls with an unknown fingerprint': vmessTls({ utlsFingerprint: 'golang' }),
  'vmess tls with five ALPN names': vmessTls({ alpn: ['a', 'b', 'c', 'd', 'h2'] })
};

// Only the planner refuses these, so they must never be written: the document has no field for what is wrong with
// them, and Go already takes an IPv6 server, which the App does not offer to mini-box yet.
const APP_ONLY = {
  'IPv6 server': ss('aes-256-gcm', { server: '2001:db8::1' }),
  'shadowsocks plugin': ss('aes-256-gcm', { ssPlugin: { plugin: 'obfs-local', pluginOpts: 'obfs=http' } }),
  'shadowsocks over ws': ss('aes-256-gcm', { transport: { type: 'ws', path: '/', host: '', serviceName: '' } }),
  'vmess alterId 1': vmess({ alterId: 1 }),
  'vmess over grpc': vmessTls({ transport: { type: 'grpc', path: '', host: '', serviceName: 'svc' } }),
  'vmess over ws with skipped verification': vmessTls({ tlsInsecure: true, transport: ws() }),
  'trojan over grpc': trojan({ transport: { type: 'grpc', path: '', host: '', serviceName: 'svc' } }),
  'trojan over httpupgrade': trojan({ transport: { type: 'httpupgrade', path: '/', host: '', serviceName: '' } }),
  'trojan with a flow': trojan({ flow: 'xtls-rprx-vision' }),
  'vless with REALITY and an ALPN list': vless({ alpn: ['h2'] }),
  'vless without TLS': vlessTls({ tlsEnabled: false }),
  'vless over ws without TLS': vlessTls({ tlsEnabled: false, transport: ws() }),
  'vless over grpc without TLS': vlessTls({ tlsEnabled: false, transport: grpc() }),
  'vless tls with skipped verification': vlessTls({ tlsInsecure: true }),
  'vless over grpc with skipped verification': vlessTls({ tlsInsecure: true, transport: grpc() }),
  'vless over httpupgrade': vlessTls({ transport: { type: 'httpupgrade', path: '/', host: '', serviceName: '' } }),
  'vless over http': vlessTls({ transport: { type: 'http', path: '/', host: '', serviceName: '' } }),
  'anytls over grpc': anytls({ transport: grpc() }),
  'vmess with skipped verification': vmessTls({ tlsInsecure: true }),
  'vmess with REALITY': vmessTls({ reality: vless().reality }),
  'trojan by name with skipped verification': trojan({ server: NAME, tlsInsecure: true }),
  'vless by name without a server name': vless({ server: NAME, serverName: '' }),
  'hysteria2 gecko': hy2({}, { obfsType: 'gecko', obfsPassword: 'synthetic obfs' }),
  'hysteria2 salamander without its password': hy2({}, { obfsType: 'salamander', obfsPassword: ' ' }),
  'hysteria2 without h3': hy2({ alpn: ['h2'] }),
  'hysteria2 with skipped verification': hy2({ tlsInsecure: true }),
  'hysteria2 with a browser fingerprint': hy2({ utlsFingerprint: 'chrome' }),
  'tuic with skipped verification': tuic({ tlsInsecure: true }),
  'tuic with a browser fingerprint': tuic({ utlsFingerprint: 'chrome' }),
  'tuic with TLS off': tuic({ tlsEnabled: false }),
  'anytls with skipped verification': anytls({ tlsInsecure: true }),
  'anytls with TLS off': anytls({ tlsEnabled: false }),
  'anytls over ws': anytls({ transport: { type: 'ws', path: '/', host: '', serviceName: '' } }),
  'anytls with REALITY': anytls({ reality: vless().reality }),
  'anytls with a flow': anytls({ flow: 'xtls-rprx-vision' })
};

const tun = () => ({ tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: [] });
const globalSelection = () => ({
  routingPolicy: 'global_proxy', enabledServiceIds: [], userDirectDomains: [], userProxyDomains: [], userDirectExactDomains: [],
  userProxyExactDomains: [], enableIpv6Rules: false, activeRuleSetDir: '', serviceOutboundAssignments: []
});
const written = (profile) => PCM.buildMiniBoxConfig(profile, DNS, tun(), globalSelection(), false);

describe('mini-box: servers by name, Shadowsocks, VMess, Hysteria2, TUIC and AnyTLS', () => {
  before(async () => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-minibox-nodes-'));
    const done = new Set();
    for (const rel of ['core/ProfileConfigManager', 'common/ProbeModels']) transpile(rel, done);
    const load = (rel) => import(pathToFileURL(path.join(tmpDir, `${rel}.mjs`)).href);
    PCM = (await load('core/ProfileConfigManager')).ProfileConfigManager;
    SRR = (await load('core/SmartRoutingRules')).SmartRoutingRules;
    ProbeModels = await load('common/ProbeModels');
  });

  after(() => {
    if (tmpDir) fs.rmSync(tmpDir, { recursive: true, force: true });
  });

  it('runs what the app accepts for sing-box today, and leaves the rest to sing-box', () => {
    for (const [label, profile] of Object.entries(RUNS)) {
      assert.deepEqual(PCM.validateProfile(profile).errors, [], label);
      assert.equal(PCM.miniBoxNodeCompatible(profile), true, label);
      assert.notEqual(written(profile), '', label);
    }
    for (const [label, profile] of Object.entries({ ...REFUSED, ...APP_ONLY })) {
      assert.equal(PCM.miniBoxNodeCompatible(profile), false, label);
      assert.equal(written(profile), '', `${label}: no document, so nothing runs in its place`);
    }
  });

  it('writes the same server, TLS name and cipher the sing-box document of the node has', () => {
    for (const [label, profile] of Object.entries(RUNS)) {
      const mini = JSON.parse(written(profile));
      const built = PCM.buildSingBoxConfig(profile, { ...DNS }, tun(), globalSelection(), SRR.createBuiltinServiceGroups(), '', '', [], undefined);
      assert.equal(built.valid, true, `${label}: ${JSON.stringify(built.validation)}`);
      const sing = JSON.parse(built.configJson).outbounds.find((o) => o.tag === 'proxy');
      assert.equal(sing.type, mini.protocol, label);
      assert.equal(sing.server, mini.server, label);
      assert.equal(sing.server_port, mini.server_port, label);
      assert.equal(sing.tls?.server_name, mini.server_name, `${label}: TLS name`);
      assert.equal(sing.method, mini.method, label);
      assert.equal(sing.password, mini.password, label);
      assert.equal(sing.uuid, mini.uuid, label);
      assert.equal(sing.obfs?.password, mini.obfs_password, label);
      assert.equal(sing.up_mbps, mini.up_mbps, label);
      assert.equal(sing.down_mbps, mini.down_mbps, label);
      assert.equal(sing.congestion_control, mini.congestion_control, label);
      assert.equal(sing.udp_relay_mode, mini.udp_relay_mode, label);
      // Hysteria2 always speaks h3, a WebSocket is opened with http/1.1 alone and gRPC with h2: no list is written for them.
      const own = mini.protocol === 'hysteria2' || mini.ws_path !== undefined || mini.grpc === true;
      assert.equal(own ? undefined : sing.tls?.alpn?.join(','), mini.alpn, label);
      const path = sing.transport?.path;
      assert.equal(sing.transport?.type, mini.grpc === true ? 'grpc' : mini.ws_path === undefined ? undefined : 'ws', label);
      assert.equal(sing.transport?.service_name, mini.grpc_service_name, label);
      assert.equal(path === undefined || path.startsWith('/') ? path : `/${path}`, mini.ws_path, label);
      assert.equal(sing.transport?.headers?.Host, mini.ws_host, label);
      assert.equal(sing.transport?.max_early_data, mini.ws_early_data, label);
      assert.equal(sing.transport?.early_data_header_name, mini.ws_early_data_header, label);
      assert.equal(sing.tls?.utls?.fingerprint, mini.utls_fingerprint, label);
      assert.equal(mini.protocol === 'vmess' ? sing.security : undefined, mini.security, label);
      // Trojan always has TLS and REALITY shows by its key. The document says it where a node may be without.
      assert.equal(['vmess', 'vless'].includes(mini.protocol) && sing.tls?.enabled === true && sing.tls.reality === undefined, mini.tls === true, label);
      assert.equal(sing.tls?.reality?.public_key, mini.reality_public_key, label);
      assert.equal(sing.tls?.insecure, undefined, `${label}: the certificate is checked`);
      assert.equal(mini.protocol === 'vless' ? sing.flow ?? '' : undefined, mini.flow, label);
    }
  });

  it('leaves no field of a node out of the document', () => {
    for (const [label, profile] of Object.entries(RUNS)) {
      const doc = JSON.parse(written(profile));
      const node = JSON.parse(JSON.stringify(PCM.miniNodeFields(profile)));
      assert.deepEqual(Object.fromEntries(Object.keys(node).map((k) => [k, doc[k]])), node, label);
    }
  });

  it('sets only the fields of the protocol', () => {
    const own = (label) => Object.keys(JSON.parse(written(RUNS[label])))
      .filter((k) => !['linkflow_core', 'policy', 'dns_ip', 'local_dns_ip', 'bypass_private', 'inbounds'].includes(k));
    assert.deepEqual(own('trojan by name'), ['protocol', 'server', 'server_port', 'server_name', 'password']);
    assert.deepEqual(own('shadowsocks with a leftover server name'), ['protocol', 'server', 'server_port', 'password', 'method']);
    assert.deepEqual(own('vmess with a leftover server name, TLS off'), ['protocol', 'server', 'server_port', 'uuid', 'security']);
    assert.deepEqual(own('vmess tls'), ['protocol', 'server', 'server_port', 'server_name', 'uuid', 'security', 'tls']);
    assert.deepEqual(own('hysteria2 salamander with bandwidth'),
      ['protocol', 'server', 'server_port', 'server_name', 'password', 'obfs_password', 'up_mbps', 'down_mbps']);
    assert.deepEqual(own('hysteria2 with empty options'), ['protocol', 'server', 'server_port', 'server_name', 'password']);
    assert.deepEqual(own('tuic'),
      ['protocol', 'server', 'server_port', 'server_name', 'password', 'uuid', 'alpn', 'congestion_control', 'udp_relay_mode']);
    assert.deepEqual(own('anytls'), ['protocol', 'server', 'server_port', 'server_name', 'password']);
    assert.deepEqual(own('anytls as subscriptions write it'),
      ['protocol', 'server', 'server_port', 'server_name', 'password', 'utls_fingerprint', 'alpn']);
    assert.deepEqual(own('trojan over ws, everything set'), ['protocol', 'server', 'server_port', 'server_name', 'password', 'utls_fingerprint',
      'ws_path', 'ws_host', 'ws_early_data', 'ws_early_data_header']);
    assert.deepEqual(own('trojan over ws'), ['protocol', 'server', 'server_port', 'server_name', 'password', 'ws_path']);
    assert.deepEqual(own('vmess over ws, leftovers of TLS'), ['protocol', 'server', 'server_port', 'uuid', 'security', 'ws_path']);
    assert.deepEqual(own('vmess with an ALPN override'), ['protocol', 'server', 'server_port', 'server_name', 'uuid', 'security', 'tls', 'alpn']);
    const vlessOwn = ['protocol', 'server', 'server_port', 'server_name', 'uuid', 'flow'];
    assert.deepEqual(own('vless tls'), [...vlessOwn, 'tls']);
    assert.deepEqual(own('vless tls as subscriptions write it'), [...vlessOwn, 'utls_fingerprint', 'tls', 'alpn']);
    assert.deepEqual(own('vless over ws and tls, everything set'), [...vlessOwn, 'utls_fingerprint', 'tls',
      'ws_path', 'ws_host', 'ws_early_data', 'ws_early_data_header']);
    assert.deepEqual(own('vless over grpc, everything set'), [...vlessOwn, 'utls_fingerprint', 'tls', 'grpc', 'grpc_service_name']);
    assert.deepEqual(own('vless over grpc in REALITY, a leftover ALPN list'),
      [...vlessOwn, 'reality_public_key', 'reality_short_id', 'utls_fingerprint', 'grpc', 'grpc_service_name']);
    assert.equal(written(RUNS['tuic new_reno with 0-RTT allowed']).includes('rtt'), false, '0-RTT is never asked for');
  });

  it('carries Hysteria2 and TUIC as other exits, next to a Hysteria2 primary', () => {
    const others = [RUNS['hysteria2 salamander with bandwidth'], RUNS['tuic cubic over streams'], RUNS['trojan over ws, everything set']].map((p, i) => ({ ...p, profileId: `p_q${i + 1}` }));
    const services = ['google_youtube', 'openai_chatgpt_web', 'google_search'];
    const plan = PCM.planMiniBoxRun({
      profile: RUNS['hysteria2'], dns: DNS, tun: tun(),
      selection: {
        ...globalSelection(), routingPolicy: 'overseas_proxy', enabledServiceIds: services,
        serviceOutboundAssignments: services.map((serviceId, i) => ({
          serviceId, profileId: others[i].profileId, profileName: 'Other', outboundTag: `proxy_node_${i + 1}`, dnsServerTag: `dns_node_${i + 1}`
        }))
      },
      serviceGroups: SRR.createBuiltinServiceGroups(), usesClashGroups: false, hasExtraNodes: true, cnDomainsPath: '', cnIpPath: '',
      extraNodes: others.map((profile, i) => ({ profileId: profile.profileId, outboundTag: `proxy_node_${i + 1}`, dnsServerTag: `dns_node_${i + 1}`, profile }))
    });
    assert.deepEqual(plan.refusals, []);
    const doc = JSON.parse(plan.configJson);
    const byProtocol = Object.fromEntries(doc.outbounds.map((o) => [o.protocol, { ...o, tag: '' }]));
    assert.equal(doc.protocol, 'hysteria2');
    assert.deepEqual(byProtocol.hysteria2, { tag: '', protocol: 'hysteria2', server: '203.0.113.7', server_port: 443,
      server_name: 'tls.example.test', password: 'synthetic-password', obfs_password: 'synthetic obfs', up_mbps: 50, down_mbps: 300 });
    assert.deepEqual(byProtocol.tuic, { tag: '', protocol: 'tuic', server: '203.0.113.7', server_port: 443, server_name: 'tls.example.test',
      password: 'synthetic-tuic', uuid: UUID, alpn: 'h3,spdy/3.1', congestion_control: 'cubic', udp_relay_mode: 'quic' });
    assert.deepEqual(byProtocol.trojan, { tag: '', protocol: 'trojan', server: NAME, server_port: 443, server_name: NAME, password: 'synthetic-password',
      utls_fingerprint: 'chrome', ws_path: '/a%20b/ws', ws_host: 'front.example.test', ws_early_data: 2048, ws_early_data_header: 'X-Early' });
  });

  it('carries them as the other exits of a smart-routing plan too', () => {
    const others = [RUNS['shadowsocks aes-256-gcm by name'], RUNS['vmess tls by name, no server name of its own'], RUNS['anytls as subscriptions write it']]
      .map((p, i) => ({ ...p, profileId: `p_x${i + 1}` }));
    const services = ['google_youtube', 'openai_chatgpt_web', 'google_search'];
    const plan = PCM.planMiniBoxRun({
      profile: RUNS['vmess aes-128-gcm'], dns: DNS, tun: tun(),
      selection: {
        ...globalSelection(), routingPolicy: 'overseas_proxy', enabledServiceIds: services,
        serviceOutboundAssignments: services.map((serviceId, i) => ({
          serviceId, profileId: others[i].profileId, profileName: 'Other', outboundTag: `proxy_node_${i + 1}`, dnsServerTag: `dns_node_${i + 1}`
        }))
      },
      serviceGroups: SRR.createBuiltinServiceGroups(), usesClashGroups: false, hasExtraNodes: true, cnDomainsPath: '', cnIpPath: '',
      extraNodes: others.map((profile, i) => ({ profileId: profile.profileId, outboundTag: `proxy_node_${i + 1}`, dnsServerTag: `dns_node_${i + 1}`, profile }))
    });
    assert.deepEqual(plan.refusals, []);
    const doc = JSON.parse(plan.configJson);
    assert.equal(doc.protocol, 'vmess');
    const byProtocol = Object.fromEntries(doc.outbounds.map((o) => [o.protocol, o]));
    assert.deepEqual(Object.keys(byProtocol).sort(), ['anytls', 'shadowsocks', 'vmess']);
    assert.deepEqual({ ...byProtocol.anytls, tag: '' }, { tag: '', protocol: 'anytls', server: NAME, server_port: 443,
      server_name: 'tls.example.test', password: 'synthetic-password', utls_fingerprint: 'chrome', alpn: 'h2,http/1.1' });
    assert.deepEqual({ ...byProtocol.shadowsocks, tag: '' },
      { tag: '', protocol: 'shadowsocks', server: NAME, server_port: 8388, password: 'synthetic-password', method: 'aes-256-gcm' });
    assert.deepEqual({ ...byProtocol.vmess, tag: '' },
      { tag: '', protocol: 'vmess', server: NAME, server_port: 443, server_name: NAME, uuid: UUID, security: 'auto', tls: true });
  });

  it('carries VLESS over TLS, WebSocket and gRPC as other exits, field by field', () => {
    const others = ['vless over grpc, everything set', 'vless over ws and tls, everything set', 'vless over grpc in REALITY']
      .map((name, i) => ({ ...RUNS[name], profileId: `p_v${i + 1}` }));
    const services = ['google_youtube', 'openai_chatgpt_web', 'google_search'];
    const plan = PCM.planMiniBoxRun({
      profile: RUNS['vless tls with vision'], dns: DNS, tun: tun(),
      selection: {
        ...globalSelection(), routingPolicy: 'overseas_proxy', enabledServiceIds: services,
        serviceOutboundAssignments: services.map((serviceId, i) => ({
          serviceId, profileId: others[i].profileId, profileName: 'Other', outboundTag: `proxy_node_${i + 1}`, dnsServerTag: `dns_node_${i + 1}`
        }))
      },
      serviceGroups: SRR.createBuiltinServiceGroups(), usesClashGroups: false, hasExtraNodes: true, cnDomainsPath: '', cnIpPath: '',
      extraNodes: others.map((profile, i) => ({ profileId: profile.profileId, outboundTag: `proxy_node_${i + 1}`, dnsServerTag: `dns_node_${i + 1}`, profile }))
    });
    assert.deepEqual(plan.refusals, []);
    const doc = JSON.parse(plan.configJson);
    assert.deepEqual([doc.protocol, doc.tls, doc.flow], ['vless', true, 'xtls-rprx-vision']);
    const exit = (match) => ({ ...doc.outbounds.find(match), tag: '' });
    assert.equal(doc.outbounds.length, 3);
    const node = { tag: '', protocol: 'vless', server: NAME, server_port: 443, uuid: UUID, flow: '' };
    assert.deepEqual(exit((o) => o.ws_path !== undefined), { ...node, server_name: NAME, tls: true, utls_fingerprint: 'chrome',
      ws_path: '/a%20b/ws', ws_host: 'front.example.test', ws_early_data: 2048, ws_early_data_header: 'X-Early' });
    assert.deepEqual(exit((o) => o.grpc && o.tls), { ...node, server_name: 'tls.example.test', tls: true, utls_fingerprint: 'firefox',
      grpc: true, grpc_service_name: 'synthetic.Service_1-a' });
    assert.deepEqual(exit((o) => o.grpc && !o.tls), { ...node, server_name: 'reality.example.test', reality_public_key: KEY,
      reality_short_id: '0123456789abcdef', utls_fingerprint: 'chrome', grpc: true, grpc_service_name: 'svc' });
  });

  it('says in three languages what it runs, without a credential or a server', () => {
    for (const refusal of ['node', 'exit_node']) {
      for (const locale of ['zh-Hans', 'zh-Hant', 'en']) {
        const text = PCM.describeMiniBoxRun({ configJson: '', refusals: [refusal], rejectedPatterns: [] }, locale);
        for (const word of ['Trojan', 'VLESS', 'REALITY', 'WebSocket', 'gRPC', 'Shadowsocks', 'VMess', 'Hysteria2', 'TUIC', 'AnyTLS', 'IPv4']) assert.ok(text.includes(word), `${refusal} ${locale}: ${text}`);
        assert.match(text, { 'zh-Hans': /域名/, 'zh-Hant': /網域/, en: /host name/ }[locale]);
      }
    }
    const refused = PCM.planMiniBoxRun({
      profile: APP_ONLY['vmess alterId 1'], dns: DNS, tun: tun(), selection: globalSelection(), serviceGroups: SRR.createBuiltinServiceGroups(),
      usesClashGroups: false, hasExtraNodes: false, cnDomainsPath: '', cnIpPath: '', extraNodes: []
    });
    assert.deepEqual(refused.refusals, ['node']);
    assert.doesNotMatch(PCM.describeMiniBoxRun(refused, 'en'), new RegExp(`${UUID}|203\\.0\\.113`));
  });

  it('keeps the file Go checks in step with the planner', () => {
    const cases = [];
    for (const [verdict, group] of [['runs', RUNS], ['refused', REFUSED], ['app_only', APP_ONLY]]) {
      for (const [name, profile] of Object.entries(group)) {
        // For a refused node: the fields as the writer would put them, had the check let the node through.
        cases.push({ name, verdict, node: PCM.miniNodeFields(profile) });
      }
    }
    const document = JSON.parse(written(RUNS['vmess tls']));
    for (const k of ['protocol', 'server', 'server_port', 'server_name', 'uuid', 'security', 'tls']) delete document[k];
    // Every node it runs, as a backup of another one: eight to a document, the most the App writes.
    const names = Object.keys(RUNS);
    const backups = [];
    for (let i = 0; i < names.length; i += 8) {
      const nodes = names.slice(i, i + 8).map((name, n) => ({
        profileId: `p_b${n + 1}`, outboundTag: SRR.buildOutboundTagForProfile(`p_b${n + 1}`), dnsServerTag: '', profile: { ...RUNS[name], profileId: `p_b${n + 1}` }
      }));
      const plan = PCM.planMiniBoxRun({
        profile: RUNS['vmess tls'], dns: DNS, tun: tun(), selection: globalSelection(), serviceGroups: SRR.createBuiltinServiceGroups(),
        usesClashGroups: false, hasExtraNodes: false, cnDomainsPath: '', cnIpPath: '', extraNodes: [], backups: nodes
      });
      assert.deepEqual(plan.refusals, []);
      assert.deepEqual(plan.backups.map((b) => b.profileId), nodes.map((b) => b.profileId), 'none is left out');
      backups.push({ names: names.slice(i, i + 8), document: JSON.parse(plan.configJson) });
    }
    const text = `${JSON.stringify({ document, cases, backups }, null, 1)}\n`;
    if (process.env.UPDATE_MINIBOX_FIXTURES === '1') fs.writeFileSync(FIXTURE, text, 'utf8');
    assert.equal(fs.readFileSync(FIXTURE, 'utf8'), text, 'testdata/mini_nodes.json is out of date: see the top of this file');
    const go = fs.readFileSync(path.join(GO_ENGINE, 'mini_node.go'), 'utf8');
    const methods = /var miniShadowsocksMethods = \[\]string\{([\s\S]*?)\n\}/.exec(go);
    assert.deepEqual([...methods[1].matchAll(/"([a-z0-9-]+)"/g)].map((m) => m[1]), [...PCM.MINI_SHADOWSOCKS_METHODS]);
  });
});
