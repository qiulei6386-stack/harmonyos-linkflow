// mini-box VLESS over REALITY in the App (ProfileConfigManager.miniBoxCompatible / buildMiniBoxConfig):
// TCP/RAW and xtls-rprx-vision nodes run on mini-box when the user picks it by hand (this legacy call is
// global proxy only; smart routing goes through planMiniBoxRun). UDP runs as XUDP (minibox_vless_udp.test.mjs);
// other transports and flows, VLESS over plain TLS, ALPN overrides and skipped certificate checks stay with
// sing-box. The document must be what Go parseMini
// reads. sing-box remains the default; its config for the same node is unchanged. Synthetic values only.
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
const GO_ENGINE = path.join(REPO_ROOT, 'core', 'linkflow-singbox', 'pkg', 'engine');

let tmpDir = '';
let PCM;
let SRR;
let ProbeModels;

function transpileClosure(entryRel, outRoot, done) {
  const queue = [entryRel];
  while (queue.length > 0) {
    const rel = queue.pop();
    if (done.has(rel)) {
      continue;
    }
    done.add(rel);
    const raw = fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
    const stripped = stripTypeScriptTypes(raw, { mode: 'transform' });
    const rewritten = stripped.replace(/from\s+(['"])(\.[^'"]+)\1/g, (_m, q, spec) => {
      queue.push(`${path.posix.normalize(path.posix.join(path.posix.dirname(rel), spec))}.ets`);
      return `from ${q}${spec}.mjs${q}`;
    });
    const outPath = path.join(outRoot, rel.replace(/\.ets$/, '.mjs'));
    fs.mkdirSync(path.dirname(outPath), { recursive: true });
    fs.writeFileSync(outPath, rewritten, 'utf8');
  }
}

const UUID = '6f1e3c2a-9b4d-4e8f-a1c2-3d4e5f607182';
const KEY = Buffer.from(Array.from({ length: 32 }, (_v, i) => i + 1)).toString('base64url');
const TLS_DNS = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'tls', bypassPrivateCidrs: true };

function vless(extra = {}, realityExtra = {}) {
  return {
    profileId: 'p_reality', label: 'synthetic', protocol: 'vless', server: '203.0.113.7', serverPort: 443,
    credential: UUID, tlsEnabled: true, serverName: 'reality.example.test', cipherMethod: '', alterId: 0,
    reality: { publicKey: KEY, shortId: '0123456789abcdef', fingerprint: 'chrome', flow: 'xtls-rprx-vision', ...realityExtra },
    ...extra
  };
}

function trojan(extra = {}) {
  return {
    profileId: 'p_trojan', label: 'synthetic', protocol: 'trojan', server: '203.0.113.5', serverPort: 443,
    credential: 'synthetic-password', tlsEnabled: true, serverName: 'node.example.test', cipherMethod: '', alterId: 0,
    ...extra
  };
}

function tun() {
  return { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: [] };
}

function globalSelection() {
  return {
    routingPolicy: 'global_proxy', enabledServiceIds: [], userDirectDomains: [], userProxyDomains: [],
    userDirectExactDomains: [], userProxyExactDomains: [], enableIpv6Rules: false, activeRuleSetDir: '',
    serviceOutboundAssignments: []
  };
}

// The JSON tags of a Go struct in mini_select.go.
function goJsonTags(structName) {
  const src = fs.readFileSync(path.join(GO_ENGINE, 'mini_select.go'), 'utf8');
  const body = new RegExp(`type ${structName} struct \\{([\\s\\S]*?)\\n\\}`).exec(src);
  assert.ok(body, structName);
  // An embedded struct (a line holding only a type name) lends its fields to the document.
  const embedded = [...body[1].matchAll(/^\t([A-Za-z]\w*)$/gm)].flatMap((m) => goJsonTags(m[1]));
  return [...[...body[1].matchAll(/json:"([a-z_]+)"/g)].map((m) => m[1]), ...embedded];
}

describe('mini-box VLESS REALITY entry (TCP/RAW and Vision, global proxy only)', () => {
  before(async () => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-minibox-vless-'));
    const done = new Set();
    for (const entry of ['core/ProfileConfigManager.ets', 'common/ProbeModels.ets']) {
      transpileClosure(entry, tmpDir, done);
    }
    const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
    PCM = (await load('core/ProfileConfigManager.mjs')).ProfileConfigManager;
    SRR = (await load('core/SmartRoutingRules.mjs')).SmartRoutingRules;
    ProbeModels = await load('common/ProbeModels.mjs');
  });

  after(() => {
    if (tmpDir) {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('runs REALITY nodes over TCP/RAW or Vision, exactly as the profile validation accepts them', () => {
    for (const [label, profile] of [
      ['vision', vless()],
      ['raw', vless({}, { flow: '' })],
      ['no short id', vless({}, { shortId: '' })],
      ['explicit tcp transport', vless({ transport: { type: 'tcp', path: '', host: '', serviceName: '' } })],
      ['matching top-level fingerprint', vless({ utlsFingerprint: 'Chrome' })],
      ['matching top-level flow', vless({ flow: 'xtls-rprx-vision' })],
      ['firefox fingerprint', vless({}, { fingerprint: 'firefox' })],
      ['server by name', vless({ server: 'node.example.test' })],
      ['inside gRPC', vless({ transport: { type: 'grpc', path: '', host: '', serviceName: 'svc' } }, { flow: '' })],
      // Without REALITY the certificate is checked instead (minibox_named_ss_vmess.test.mjs has the rest).
      ['over plain TLS', vless({ reality: undefined })]
    ]) {
      assert.equal(PCM.validateProfile(profile).valid, true, `${label}: ${PCM.validateProfile(profile).errors}`);
      assert.equal(PCM.miniBoxNodeCompatible(profile), true, label);
      assert.equal(PCM.miniBoxCompatible(profile, 'global_proxy', 1400, false), true, label);
    }
    assert.equal(PCM.miniBoxCompatible(trojan(), 'global_proxy', 1400, false), true, 'Trojan unchanged');
  });

  it('leaves every unverified combination with sing-box', () => {
    const refused = [
      ['ws transport', vless({ transport: { type: 'ws', path: '/', host: '', serviceName: '' } })],
      ['ws transport without a flow', vless({ transport: { type: 'ws', path: '/', host: '', serviceName: '' } }, { flow: '' })],
      ['vision inside a grpc transport', vless({ transport: { type: 'grpc', path: '', host: '', serviceName: 'svc' } })],
      ['httpupgrade transport', vless({ transport: { type: 'httpupgrade', path: '/', host: '', serviceName: '' } })],
      ['http transport', vless({ transport: { type: 'http', path: '/', host: '', serviceName: '' } })],
      ['vision over UDP 443', vless({}, { flow: 'xtls-rprx-vision-udp443' })],
      ['skipped verification', vless({ tlsInsecure: true })],
      ['ALPN override', vless({ alpn: ['h2'] })],
      ['VLESS over plain TLS, skipped verification', vless({ reality: undefined, tlsInsecure: true })],
      ['VLESS without TLS', vless({ reality: undefined, tlsEnabled: false })],
      ['TLS disabled', vless({ tlsEnabled: false })],
      ['short public key', vless({}, { publicKey: KEY.slice(1) })],
      ['odd short id', vless({}, { shortId: 'abc' })],
      ['unknown fingerprint', vless({}, { fingerprint: 'golang' })],
      ['conflicting top-level fingerprint', vless({ utlsFingerprint: 'firefox' })],
      ['conflicting top-level flow', vless({ flow: 'xtls-rprx-direct' })],
      ['name instead of UUID', vless({ credential: 'user@example.test' })],
      ['nil UUID', vless({ credential: '00000000-0000-0000-0000-000000000000' })],
      ['server with one label', vless({ server: 'localhost' })],
      ['server that only looks like an address', vless({ server: '203.0.113.300' })],
      ['IPv6 server', vless({ server: '2001:db8::1' })],
      ['address as server name', vless({ serverName: '203.0.113.7' })],
      ['no server name', vless({ serverName: '' })],
      ['Trojan with REALITY', trojan({ reality: vless().reality })],
      ['VMess with REALITY', vless({ protocol: 'vmess' })],
      ['AnyTLS with REALITY', vless({ protocol: 'anytls' })],
      ['an unknown protocol', vless({ protocol: 'wireguard', reality: undefined })]
    ];
    for (const [label, profile] of refused) {
      assert.equal(PCM.miniBoxCompatible(profile, 'global_proxy', 1400, false), false, label);
      assert.equal(PCM.buildMiniBoxConfig(profile, TLS_DNS, tun(), globalSelection(), false), '', label);
    }
    for (const policy of ['overseas_proxy', 'designated_only']) {
      assert.equal(PCM.miniBoxCompatible(vless(), policy, 1400, false), false, `smart routing stays closed: ${policy}`);
    }
    assert.equal(PCM.miniBoxCompatible(vless(), 'global_proxy', 1279, false), false, 'MTU');
    assert.equal(PCM.miniBoxCompatible(vless(), 'global_proxy', 1400, true), false, 'custom rules');
  });

  it('writes the VLESS document Go parseMini reads, and leaves the Trojan one as it was', () => {
    const doc = JSON.parse(PCM.buildMiniBoxConfig(vless(), TLS_DNS, tun(), globalSelection(), false));
    assert.deepEqual(Object.keys(doc), [
      'linkflow_core', 'protocol', 'policy', 'server', 'server_port', 'server_name', 'uuid', 'flow',
      'reality_public_key', 'reality_short_id', 'utls_fingerprint', 'dns_ip', 'local_dns_ip', 'bypass_private', 'inbounds'
    ]);
    assert.deepEqual(doc, {
      linkflow_core: 'mini-box', protocol: 'vless', policy: 'global_proxy', server: '203.0.113.7', server_port: 443,
      server_name: 'reality.example.test', uuid: UUID, flow: 'xtls-rprx-vision', reality_public_key: KEY,
      reality_short_id: '0123456789abcdef', utls_fingerprint: 'chrome', dns_ip: '1.1.1.1', local_dns_ip: '223.5.5.5',
      bypass_private: true, inbounds: [{ type: 'tun', mtu: 1400, address: ['10.88.0.2/24'] }]
    });
    const raw = JSON.parse(PCM.buildMiniBoxConfig(vless({}, { flow: '' }), TLS_DNS, tun(), globalSelection(), false));
    assert.equal(raw.flow, '');

    const trojanText = PCM.buildMiniBoxConfig(trojan(), TLS_DNS, tun(), globalSelection(), false);
    assert.equal(trojanText, JSON.stringify({
      linkflow_core: 'mini-box', protocol: 'trojan', policy: 'global_proxy', server: '203.0.113.5', server_port: 443,
      server_name: 'node.example.test', password: 'synthetic-password', dns_ip: '1.1.1.1', local_dns_ip: '223.5.5.5',
      bypass_private: true, inbounds: [{ type: 'tun', mtu: 1400, address: ['10.88.0.2/24'] }]
    }), 'the Trojan document is byte for byte unchanged');

    // Go decodes with DisallowUnknownFields: every key must be a declared tag.
    const requestTags = goJsonTags('miniRequest');
    for (const key of [...Object.keys(doc), ...Object.keys(JSON.parse(trojanText))]) {
      assert.ok(requestTags.includes(key), `Go miniRequest declares ${key}`);
    }
    for (const key of Object.keys(doc.inbounds[0])) {
      assert.ok(requestTags.includes(key), `Go inbound declares ${key}`);
    }
  });

  it('uses the same fingerprints and REALITY block as the sing-box config of the same node', () => {
    const goSrc = fs.readFileSync(path.join(GO_ENGINE, 'mini_vless.go'), 'utf8');
    const list = /var miniVLESSFingerprints = \[\]string\{([\s\S]*?)\n\}/.exec(goSrc);
    assert.ok(list, 'Go fingerprint list');
    assert.deepEqual([...list[1].matchAll(/"([a-z0-9_]+)"/g)].map((m) => m[1]), [...PCM.VALID_UTLS_FINGERPRINTS]);

    const built = PCM.buildSingBoxConfig(vless(), { ...TLS_DNS }, tun(), globalSelection(), SRR.createBuiltinServiceGroups(), '', '', [], undefined);
    assert.equal(built.valid, true, JSON.stringify(built.validation));
    const outbound = JSON.parse(built.configJson).outbounds.find((o) => o.tag === 'proxy');
    assert.equal(outbound.type, 'vless');
    assert.equal(outbound.uuid, UUID);
    assert.equal(outbound.flow, 'xtls-rprx-vision');
    // mini_vless.go miniRealityTLSDocument writes exactly this block for sing-box's REALITY client.
    assert.deepEqual(outbound.tls, {
      enabled: true, server_name: 'reality.example.test',
      utls: { enabled: true, fingerprint: 'chrome' },
      reality: { enabled: true, public_key: KEY, short_id: '0123456789abcdef' }
    });
    assert.match(goSrc, /`json:"enabled"`[\s\S]*`json:"server_name"`[\s\S]*`json:"fingerprint"`[\s\S]*`json:"public_key"`[\s\S]*`json:"short_id"`/);
  });
});
