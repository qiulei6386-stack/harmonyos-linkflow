// mini-box VLESS UDP (item 2 of the 12-21 16:25 task list). The App's sing-box documents give a VLESS node no
// packet_encoding, so sing-box carries its UDP as XUDP; mini-box carries it the same way, one XUDP session on
// its own REALITY connection per connected flow, with sing-vmess's client (never a hand-written framing),
// and refuses UDP outright in a build without that hook (never TCP in its place, never direct). The Go
// behaviour itself is in pkg/engine (mini_vless_udp_test.go, mini_vless_udp_engine_test.go,
// mini_vless_udp_interop_test.go); this suite pins the App side and the wiring. Synthetic values only.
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
    if (done.has(rel)) continue;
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

function goSource(name) {
  return fs.readFileSync(path.join(GO_ENGINE, name), 'utf8');
}

// The brace-balanced block that opens at the first `{` at or after `needle`.
function blockAfter(src, needle) {
  const at = src.indexOf(needle);
  assert.ok(at >= 0, `missing: ${needle}`);
  const open = src.indexOf('{', at);
  let depth = 0;
  for (let i = open; i < src.length; i++) {
    if (src[i] === '{') depth += 1;
    else if (src[i] === '}') {
      depth -= 1;
      if (depth === 0) return src.slice(open, i + 1);
    }
  }
  assert.fail(`unbalanced block after: ${needle}`);
}

const UUID = '6f1e3c2a-9b4d-4e8f-a1c2-3d4e5f607182';
const KEY = Buffer.from(Array.from({ length: 32 }, (_v, i) => i + 1)).toString('base64url');
const DNS = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'tls', bypassPrivateCidrs: true };

function vless(flow) {
  return {
    profileId: 'p_reality', label: 'synthetic', protocol: 'vless', server: '203.0.113.7', serverPort: 443,
    credential: UUID, tlsEnabled: true, serverName: 'reality.example.test', cipherMethod: '', alterId: 0,
    reality: { publicKey: KEY, shortId: '0123456789abcdef', fingerprint: 'chrome', flow }
  };
}

describe('mini-box VLESS UDP as XUDP', () => {
  before(async () => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-minibox-vless-udp-'));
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
    if (tmpDir) fs.rmSync(tmpDir, { recursive: true, force: true });
  });

  it('matches what sing-box runs for the same node: no packet encoding named, so XUDP', () => {
    const tun = { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: [] };
    const selection = {
      routingPolicy: 'global_proxy', enabledServiceIds: [], userDirectDomains: [], userProxyDomains: [],
      userDirectExactDomains: [], userProxyExactDomains: [], enableIpv6Rules: false, activeRuleSetDir: '',
      serviceOutboundAssignments: []
    };
    for (const flow of ['', 'xtls-rprx-vision']) {
      const built = PCM.buildSingBoxConfig(vless(flow), { ...DNS }, tun, selection, SRR.createBuiltinServiceGroups(), '', '', [], undefined);
      assert.equal(built.valid, true);
      const outbound = JSON.parse(built.configJson).outbounds.find((o) => o.tag === 'proxy');
      assert.equal(outbound.type, 'vless');
      assert.equal(Object.hasOwn(outbound, 'packet_encoding'), false, `${flow || 'raw'}: sing-box's default (xudp) applies`);
      // The mini-box document of the same node: the same node fields, no UDP switch to set.
      const mini = JSON.parse(PCM.planMiniBoxRun({
        profile: vless(flow), dns: { ...DNS }, tun, selection, serviceGroups: undefined, cnDomainsPath: '', cnIpPath: '',
        hasExtraNodes: false, usesClashGroups: false
      }).configJson);
      assert.equal(mini.protocol, 'vless');
      assert.equal(mini.flow, flow);
    }
  });

  it('opens one XUDP session per UDP flow with the library client, and refuses UDP without it', () => {
    const adapter = goSource('mini_vless.go');
    const connect = blockAfter(adapter, 'func (d *miniVLESSDialer) connect(');
    assert.match(connect, /case "udp":\s*if d\.packet == nil \{\s*return nil, errMiniVLESSUDP/);
    assert.match(connect, /return newMiniVLESSDatagram\(stream, raw, target\), nil/);
    assert.doesNotMatch(connect, /"tcp"[^\n]*udp|DialContext|Direct/, 'no TCP stand-in, no direct dial');
    const read = blockAfter(adapter, 'func (d *miniVLESSDatagram) Read(');
    assert.match(read, /d\.foreign\.Add\(1\)/, 'another address is dropped and counted');
    assert.match(read, /if d\.failed\.Load\(\) \{\s*return 0, net\.ErrClosed/, 'nothing after Abort or Close');
    assert.match(blockAfter(adapter, 'func (d *miniVLESSDatagram) Abort('), /return d\.raw\.Close\(\)/);

    const library = goSource('mini_vless_singbox.go');
    assert.match(blockAfter(library, 'func newMiniVLESSLibraryDialer('), /d\.packet = miniVLESSXUDP\(client\)/);
    const hook = goSource('mini_vless_udp_singbox.go');
    assert.match(hook, /^\/\/go:build singbox$/m);
    assert.match(hook, /client\.DialEarlyXUDPPacketConn\(conn, M\.ParseSocksaddr\(target\)\)/);
    for (const name of ['mini_vless_udp_test.go', 'mini_vless_udp_engine_test.go', 'mini_vless_udp_interop_test.go']) {
      assert.ok(fs.existsSync(path.join(GO_ENGINE, name)), name);
    }
  });
});
