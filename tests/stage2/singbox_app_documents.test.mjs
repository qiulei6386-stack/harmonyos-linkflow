// The sing-box documents the App can write, one or more for each type a document may name. The core links only those
// types (core/linkflow-singbox/pkg/engine/registry_singbox.go), so a type that is written but not linked would refuse the
// connection. This suite writes them to a file, and Go opens every one (TestAppDocumentsOpen).
// After a change: UPDATE_APP_DOCUMENTS=1 node --test tests/stage2/singbox_app_documents.test.mjs
// Synthetic nodes only.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { after, before, describe, it } from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const ETS = path.join(ROOT, 'app', 'entry', 'src', 'main', 'ets');
const ENGINE = path.join(ROOT, 'core', 'linkflow-singbox', 'pkg', 'engine');
const FIXTURE = path.join(ENGINE, 'testdata', 'app_documents.json');
const UUID = '6f1e3c2a-9b4d-4e8f-a1c2-3d4e5f607182';
const KEY = Buffer.from(Array.from({ length: 32 }, (_v, i) => i + 1)).toString('base64url');

let tmpDir;
let PCM;
let SRR;
let ProbeModels;

function transpile(rel, done) {
  if (done.has(rel)) return;
  done.add(rel);
  let code = fs.readFileSync(path.join(ETS, `${rel}.ets`), 'utf8');
  code = code.replace(/(from\s+['"])(\.[^'"]+)(['"])/g, (_, a, spec, b) => {
    transpile(path.posix.normalize(path.posix.join(path.posix.dirname(rel), spec)), done);
    return `${a}${spec}.mjs${b}`;
  });
  const out = path.join(tmpDir, `${rel}.mjs`);
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, stripTypeScriptTypes(code, { mode: 'transform' }), 'utf8');
}

const base = (protocol, extra = {}) => ({
  profileId: 'p_node', label: 'synthetic', protocol, server: '203.0.113.7', serverPort: 443, credential: 'synthetic-password',
  tlsEnabled: true, serverName: 'tls.example.test', cipherMethod: '', alterId: 0, ...extra
});
const via = (type) => ({ transport: { type, path: type === 'grpc' ? '' : '/p', host: '', serviceName: type === 'grpc' ? 'svc' : '' } });
const NODES = {
  trojan: base('trojan'),
  'trojan over ws': base('trojan', via('ws')),
  'trojan over grpc': base('trojan', via('grpc')),
  'vless REALITY vision': base('vless', { credential: UUID, reality: { publicKey: KEY, shortId: '01', fingerprint: 'chrome', flow: 'xtls-rprx-vision' } }),
  'vless over httpupgrade': base('vless', { credential: UUID, ...via('httpupgrade') }),
  'vless over http': base('vless', { credential: UUID, ...via('http') }),
  'vmess in the clear': base('vmess', { credential: UUID, tlsEnabled: false, serverName: '' }),
  'vmess with a fingerprint': base('vmess', { credential: UUID, utlsFingerprint: 'chrome', alpn: ['h2', 'http/1.1'] }),
  shadowsocks: base('shadowsocks', { tlsEnabled: false, cipherMethod: 'aes-256-gcm' }),
  'shadowsocks 2022': base('shadowsocks', { tlsEnabled: false, cipherMethod: '2022-blake3-aes-128-gcm', credential: Buffer.alloc(16, 7).toString('base64') }),
  'shadowsocks with obfs': base('shadowsocks', { tlsEnabled: false, cipherMethod: 'aes-256-gcm', ssPlugin: { plugin: 'obfs-local', pluginOpts: 'obfs=http;obfs-host=front.example.test' } }),
  'shadowsocks with v2ray-plugin': base('shadowsocks', { tlsEnabled: false, cipherMethod: 'aes-256-gcm', ssPlugin: { plugin: 'v2ray-plugin', pluginOpts: 'tls;host=front.example.test' } }),
  hysteria2: base('hysteria2', { hysteria2: { obfsType: 'salamander', obfsPassword: 'synthetic obfs', upMbps: 50, downMbps: 300 } }),
  tuic: base('tuic', { credential: UUID, tuic: { password: 'synthetic', congestionControl: 'bbr', udpRelayMode: 'native' } }),
  anytls: base('anytls', { utlsFingerprint: 'chrome' })
};

const DNS = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '8.8.8.8', remoteDnsType: 'tls', bypassPrivateCidrs: true };
const tun = (extra = {}) => ({ tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: [], ...extra });
const selection = (extra = {}) => ({
  routingPolicy: 'global_proxy', enabledServiceIds: [], userDirectDomains: [], userProxyDomains: [], userDirectExactDomains: [],
  userProxyExactDomains: [], enableIpv6Rules: false, activeRuleSetDir: '', serviceOutboundAssignments: [], ...extra
});

function written(label, node, { dns = DNS, sel = selection(), tunnel = tun(), extra = [], groups, backups = [] } = {}) {
  const built = PCM.buildSingBoxConfig(node, { ...dns }, tunnel, sel, SRR.createBuiltinServiceGroups(), '', '', extra, groups, backups);
  assert.equal(built.valid, true, `${label}: ${JSON.stringify(built.validation)}`);
  return { name: label, document: JSON.parse(built.configJson) };
}

function documents() {
  const all = Object.entries(NODES).map(([label, node]) => written(label, node));
  for (const remoteDnsType of ['udp', 'tls', 'https']) all.push(written(`remote DNS over ${remoteDnsType}`, NODES.trojan, { dns: { ...DNS, remoteDnsType } }));
  all.push(written('IPv6', NODES.trojan, { tunnel: tun({ acceptIpv6: true }), sel: selection({ enableIpv6Rules: true }) }));
  const services = ['google_youtube', 'openai_chatgpt_web'];
  const extra = [{ profileId: 'p_x1', outboundTag: 'proxy_node_1', dnsServerTag: 'dns_node_1', profile: { ...NODES.anytls, profileId: 'p_x1' } }];
  for (const [label, routingPolicy] of [['smart routing with another exit', 'overseas_proxy'], ['only the chosen services, with another exit', 'designated_only']]) {
    all.push(written(label, NODES.trojan, {
      extra,
      sel: selection({
        routingPolicy, enabledServiceIds: services, userDirectDomains: ['direct.example.test'], userProxyDomains: ['proxied.example.test'],
        serviceOutboundAssignments: [{ serviceId: services[1], profileId: 'p_x1', profileName: 'Other', outboundTag: 'proxy_node_1', dnsServerTag: 'dns_node_1' }]
      })
    }));
  }
  all.push(written('Clash groups', NODES.trojan, {
    groups: {
      rootGroupId: 'g', rootGroupName: 'Synthetic', rootGroupType: 'select',
      leafOutbounds: ['trojan', 'anytls'].map((n, i) => ({ profileId: `p_${n}`, outboundTag: `leaf_${i}`, profile: { ...NODES[n], profileId: `p_${n}` } })),
      groupOutbounds: [
        { tag: 'proxy', type: 'selector', outbounds: ['auto', 'leaf_0', 'leaf_1'], defaultTag: 'auto' },
        { tag: 'auto', type: 'urltest', outbounds: ['leaf_0', 'leaf_1'], url: 'https://www.gstatic.com/generate_204', interval: '10m', tolerance: 50 }
      ]
    }
  }));
  // The user's backups, for which the core changes by itself: of each kind, and next to services with a node of their own.
  const backup = (name) => {
    const id = `p_${name.replaceAll(' ', '_')}`;
    return { profileId: id, outboundTag: SRR.buildOutboundTagForProfile(id), dnsServerTag: SRR.buildDnsTagForProfile(id), profile: { ...NODES[name], profileId: id } };
  };
  const kinds = Object.keys(NODES).filter((n) => n !== 'trojan');
  for (let i = 0; i < kinds.length; i += 8) {
    all.push(written(`backups, ${kinds.slice(i, i + 8).join(', ')}`, NODES.trojan, { backups: kinds.slice(i, i + 8).map(backup) }));
  }
  all.push(written('backups, one of them with a service of its own, as the node itself has', NODES.trojan, {
    extra, backups: [extra[0], backup('trojan over ws')],
    sel: selection({
      routingPolicy: 'overseas_proxy', enabledServiceIds: services,
      serviceOutboundAssignments: [
        { serviceId: services[0], profileId: 'p_node', profileName: 'Primary', outboundTag: '', dnsServerTag: '' },
        { serviceId: services[1], profileId: 'p_x1', profileName: 'Other', outboundTag: 'proxy_node_1', dnsServerTag: 'dns_node_1' }
      ]
    })
  }));
  const dry = PCM.buildDryRunTunDiagnosticConfig(DNS, tun());
  assert.equal(dry.valid, true);
  all.push({ name: 'dry run', document: JSON.parse(dry.configJson) });
  return all;
}

const typesIn = (list) => [...new Set(list.map((x) => x.type))].sort();

describe('sing-box documents the App writes', () => {
  before(async () => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-app-documents-'));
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

  it('has a document for every type the source can write, and names no other', () => {
    const src = fs.readFileSync(path.join(ETS, 'core', 'ProfileConfigManager.ets'), 'utf8');
    const union = (re) => [...re.exec(src)[1].matchAll(/'([a-z0-9-]+)'/g)].map((m) => m[1]);
    const docs = documents().map((d) => d.document);
    const outbounds = typesIn(docs.flatMap((d) => d.outbounds));
    assert.deepEqual(outbounds, [...union(/type AuthorizedProxyProtocol =([\s\S]*?);/), ...union(/interface ClashCompiledGroupOutbound \{[\s\S]*?type: ([^;]+);/),
      ...union(/FAILOVER_OUTBOUND_TYPE: string = ([^;]+);/), 'direct'].sort());
    assert.deepEqual(typesIn(docs.flatMap((d) => d.dns.servers)), union(/remoteDnsType: ([^;]+);/).sort());
    assert.deepEqual(typesIn(docs.flatMap((d) => d.inbounds)), ['tun']);
    const transports = typesIn(docs.flatMap((d) => d.outbounds).filter((o) => o.transport).map((o) => o.transport));
    assert.deepEqual(transports, union(/type ProxyTransportType = ([^;]+);/).filter((t) => t !== 'tcp').sort());
    for (const d of docs) {
      assert.deepEqual(['experimental', 'endpoints', 'services', 'certificate_providers', 'http_clients', 'ntp'].filter((k) => k in d), []);
    }
  });

  it('keeps the file Go opens in step', () => {
    const text = `${JSON.stringify(documents(), null, 1)}\n`;
    if (process.env.UPDATE_APP_DOCUMENTS === '1') fs.writeFileSync(FIXTURE, text, 'utf8');
    assert.equal(fs.readFileSync(FIXTURE, 'utf8'), text, 'testdata/app_documents.json is out of date: see the top of this file');
  });

  // Both cores refuse unnamed DNS over TLS to the address in dns-bootstrap (mini-box: local_dns_ip), taking it for the
  // tunnel's own resolver (unnamed_lookup_singbox.go). Another address in the tunnel would get past them.
  it('names the same resolver to the system and to the cores', () => {
    const service = fs.readFileSync(path.join(ETS, 'services', 'SystemProbeService.ets'), 'utf8');
    const [, tunnel] = /dnsAddresses: \['([\d.]+)'\]/.exec(service);
    const compiler = fs.readFileSync(path.join(ETS, 'core', 'ProfileConfigManager.ets'), 'utf8');
    assert.deepEqual([...compiler.matchAll(/bootstrapServerIp: '([\d.]+)'/g)].map((m) => m[1]), [tunnel]);
    for (const d of documents()) {
      assert.equal(d.document.dns.servers.find((s) => s.tag === 'dns-bootstrap').server, tunnel, d.name);
    }
  });

  it('links no list of types but its own', () => {
    for (const file of fs.readdirSync(ENGINE).filter((f) => f.endsWith('.go'))) {
      assert.doesNotMatch(fs.readFileSync(path.join(ENGINE, file), 'utf8'), /"github\.com\/sagernet\/sing-box\/include"/, file);
    }
  });
});
