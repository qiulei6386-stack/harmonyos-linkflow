// Daily feature 10: optional IPv6 tunnel (dual stack), off by default.
// - Built on the public HarmonyOS VpnConfig fields (isIPv6Accepted, IPv6 address and ::/0 route) and the
//   project's sing-box TUN (IPv6 address on the tun inbound; the Go engine already injects IPv6 packets).
// - IPv4 only (default): the tunnel's DNS answers no AAAA for apps, so names are not reached over IPv6
//   outside the tunnel; the node's own address lookup is not limited (IPv6-only / NAT64 networks).
// - Dual stack: TUN address and route for IPv6, A and AAAA answered, CN IPv6 ranges direct, LAN direct,
//   same app scope for both families.
// - The choice is fixed per connection (auto-recovery keeps it); a change applies on the next connect;
//   a device that refuses IPv6 fails clearly and is never switched to IPv4 silently.
// Synthetic profile and requests only; no device, no network.
import { describe, it, before, after } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';
import { runInNewContext } from 'node:vm';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');
const RULES_DIR = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'resources', 'rawfile', 'rules');

let tmpDir = '';
let Ipv6Mod;
let SettingsMod;
let PcmMod;
let VcrMod;
let ProbeModels;
let LocaleMod;
let RpmMod;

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

function readEts(rel) {
  return fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
}

function sliceBetween(src, startNeedle, endNeedle) {
  const start = src.indexOf(startNeedle);
  assert.ok(start >= 0, startNeedle);
  const end = src.indexOf(endNeedle, start + startNeedle.length);
  assert.ok(end > start, endNeedle);
  return src.slice(start, end);
}

class MemoryStorage {
  constructor() {
    this.map = new Map();
    this.failWrites = false;
  }
  readText(key) {
    return this.map.has(key) ? this.map.get(key) : null;
  }
  writeTextAtomic(key, value) {
    if (this.failWrites) {
      return false;
    }
    this.map.set(key, value);
    return true;
  }
  deleteKey(key) {
    this.map.delete(key);
    return true;
  }
}

const nodeHasher = {
  sha256Hex: (s) => crypto.createHash('sha256').update(s, 'utf8').digest('hex')
};

function sampleProfile() {
  return {
    profileId: 'p_ipv6_test',
    label: '合成节点',
    protocol: 'vless',
    server: 'edge.example.invalid',
    serverPort: 443,
    credential: '00000000-0000-4000-8000-00000000a601',
    tlsEnabled: true,
    serverName: 'www.example.com',
    cipherMethod: 'aes-128-gcm',
    alterId: 0,
    reality: {
      publicKey: 'Q'.repeat(43),
      shortId: 'a1b2c3d4',
      fingerprint: 'chrome',
      flow: 'xtls-rprx-vision'
    }
  };
}

function tunFor(plan) {
  const tun = {
    tunAddressCidr: '10.88.0.2/24',
    mtu: 1400,
    stack: 'gvisor',
    splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
    splitBundleNames: ['com.huawei.hmos.browser'],
    acceptIpv6: plan.acceptIpv6
  };
  if (plan.acceptIpv6) {
    tun.tunIpv6AddressCidr = plan.tunIpv6AddressCidr;
  }
  return tun;
}

function rulePack() {
  const bundled = {
    manifestJson: fs.readFileSync(path.join(RULES_DIR, 'manifest.json'), 'utf8'),
    cnDomainsJson: fs.readFileSync(path.join(RULES_DIR, 'cn_domains.json'), 'utf8'),
    cnIpJson: fs.readFileSync(path.join(RULES_DIR, 'cn_ip.json'), 'utf8'),
    serviceGroupsJson: fs.readFileSync(path.join(RULES_DIR, 'service_groups.json'), 'utf8')
  };
  return new RpmMod.RulePackManager(new MemoryStorage(), nodeHasher, '/data/storage/el2/base/files', bundled);
}

function build(plan, withSmartRouting = true) {
  const P = PcmMod.ProfileConfigManager;
  const rpm = rulePack();
  const smart = withSmartRouting
    ? {
      routingPolicy: 'overseas_proxy',
      enabledServiceIds: ['openai_chatgpt_web'],
      userDirectDomains: [],
      userProxyDomains: [],
      enableIpv6Rules: plan.enableIpv6Rules
    }
    : undefined;
  const built = P.buildSingBoxConfig(
    sampleProfile(),
    P.createDefaultDnsPolicy(),
    tunFor(plan),
    smart,
    withSmartRouting ? rpm.getServiceGroups() : undefined,
    withSmartRouting ? rpm.getActiveCnDomainsPath() : '',
    withSmartRouting ? rpm.getActiveCnIpPath() : ''
  );
  assert.equal(built.valid, true, built.validation.errors.join('; '));
  assert.equal(P.validateConfigJson(built.configJson).valid, true);
  return JSON.parse(built.configJson);
}

function request(acceptIpv6, extra = {}) {
  return {
    requestId: 'client_1_1',
    generation: 1,
    createdAtMs: 1,
    tunAddress: '10.88.0.2',
    prefixLength: 24,
    mtu: 1400,
    dnsAddresses: ['223.5.5.5'],
    splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST,
    splitBundleNames: ['com.huawei.hmos.browser'],
    includeSelfInSplit: false,
    isDefaultRoute: true,
    acceptIpv4: true,
    acceptIpv6,
    ...extra
  };
}

before(async () => {
  tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-daily-f10-'));
  const done = new Set();
  transpileClosure('core/AppSettingsStore.ets', tmpDir, done);
  transpileClosure('core/Ipv6TunnelPolicy.ets', tmpDir, done);
  transpileClosure('core/ProfileConfigManager.ets', tmpDir, done);
  transpileClosure('common/VpnConfigRules.ets', tmpDir, done);
  transpileClosure('core/RulePackManager.ets', tmpDir, done);
  transpileClosure('core/LocaleManager.ets', tmpDir, done);
  const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
  SettingsMod = await load('core/AppSettingsStore.mjs');
  Ipv6Mod = await load('core/Ipv6TunnelPolicy.mjs');
  PcmMod = await load('core/ProfileConfigManager.mjs');
  VcrMod = await load('common/VpnConfigRules.mjs');
  ProbeModels = await load('common/ProbeModels.mjs');
  RpmMod = await load('core/RulePackManager.mjs');
  LocaleMod = await load('core/LocaleManager.mjs');
});

after(() => {
  if (tmpDir && fs.existsSync(tmpDir)) {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

describe('Daily feature 10: optional IPv6 tunnel', () => {
  it('is off by default, persists the user choice, and keeps memory equal to disk on a failed save', () => {
    const storage = new MemoryStorage();
    const { AppSettingsStore, SETTINGS_STORAGE_KEY } = SettingsMod;
    const store = new AppSettingsStore(storage);
    assert.equal(store.reload().ipv6DualStackEnabled, false);
    assert.equal(store.getSnapshot().ipv6DualStackEnabled, false);

    const on = store.setIpv6DualStackEnabledDetailed(true);
    assert.equal(on.ok, true);
    assert.equal(on.snapshot.ipv6DualStackEnabled, true);
    assert.equal(new AppSettingsStore(storage).reload().ipv6DualStackEnabled, true);

    storage.failWrites = true;
    const failed = store.setIpv6DualStackEnabledDetailed(false);
    assert.equal(failed.ok, false);
    assert.equal(failed.snapshot.ipv6DualStackEnabled, true);
    assert.equal(store.getSnapshot().ipv6DualStackEnabled, true);
    assert.equal(new AppSettingsStore(storage).reload().ipv6DualStackEnabled, true);
    assert.deepEqual([...storage.map.keys()], [SETTINGS_STORAGE_KEY], 'no competing preference file');

    const broken = new MemoryStorage();
    broken.map.set(SETTINGS_STORAGE_KEY, '{nope');
    assert.equal(new AppSettingsStore(broken).reload().ipv6DualStackEnabled, false);
    broken.map.set(SETTINGS_STORAGE_KEY, JSON.stringify({ schemaVersion: 2, ipv6DualStackEnabled: 'yes' }));
    assert.equal(new AppSettingsStore(broken).reload().ipv6DualStackEnabled, false, 'only a real true turns it on');
  });

  it('session plan: IPv4 only guards AAAA, dual stack carries IPv6 everywhere', () => {
    const off = Ipv6Mod.Ipv6TunnelPolicy.planSession(false);
    assert.deepEqual(off, { acceptIpv6: false, enableIpv6Rules: false, dropTunnelAaaa: true, tunIpv6AddressCidr: '' });
    const on = Ipv6Mod.Ipv6TunnelPolicy.planSession(true);
    assert.deepEqual(on, {
      acceptIpv6: true,
      enableIpv6Rules: true,
      dropTunnelAaaa: false,
      tunIpv6AddressCidr: Ipv6Mod.IPV6_TUN_ADDRESS_CIDR
    });
    assert.equal(Ipv6Mod.IPV6_TUN_ADDRESS_CIDR, 'fd88:1088::2/126', 'same address the VPN extension gives the system');
    const ext = readEts('vpn/LinkFlowVpnExtensionAbility.ets');
    assert.ok(ext.includes("address: 'fd88:1088::2'") && ext.includes('prefixLength: 126'));
  });

  it('system VPN request: IPv4 route only by default; IPv6 address family and ::/0 only when accepted', () => {
    const V = VcrMod.VpnConfigRules;
    const v4 = V.buildProbeDescriptor(request(false), 'com.example.linkflow');
    assert.equal(v4.valid, true, v4.errors.join('; '));
    assert.deepEqual(v4.routes.map((r) => `${r.destinationAddress}/${r.prefixLength}@${r.family}`), ['0.0.0.0/0@1']);
    assert.equal(v4.acceptIpv6, false);

    const dual = V.buildProbeDescriptor(request(true), 'com.example.linkflow');
    assert.equal(dual.valid, true);
    assert.deepEqual(
      dual.routes.map((r) => `${r.destinationAddress}/${r.prefixLength}@${r.family}`),
      ['0.0.0.0/0@1', '::/0@2']
    );
    assert.equal(dual.acceptIpv6, true);
    // The same app scope applies to both families.
    assert.deepEqual(dual.trustedApplications, v4.trustedApplications);

    // An L3 rebuild re-reads the same stored request, so the families cannot change mid-connection.
    const rebuilt = V.buildProbeDescriptor(request(true), 'com.example.linkflow');
    assert.deepEqual(rebuilt.routes, dual.routes);

    // A probe without the default route never takes IPv6 either.
    const probe = V.buildProbeDescriptor(request(true, { isDefaultRoute: false }), 'com.example.linkflow');
    assert.equal(probe.routes.some((r) => r.family === 2), false);
  });

  it('sing-box config: IPv4 only answers no AAAA inside the tunnel; dual stack adds the IPv6 address', () => {
    const off = Ipv6Mod.Ipv6TunnelPolicy.planSession(false);
    const on = Ipv6Mod.Ipv6TunnelPolicy.planSession(true);
    for (const smart of [true, false]) {
      const cfg4 = build(off, smart);
      assert.deepEqual(cfg4.inbounds[0].address, ['10.88.0.2/24']);
      assert.deepEqual(cfg4.dns.rules[0], {
        inbound: ['tun-in'],
        query_type: ['AAAA'],
        action: 'predefined',
        rcode: 'NOERROR'
      }, `smart=${smart}`);
      // Only apps' queries inside the tunnel: the node address lookup (IPv6-only / NAT64 networks) is free.
      assert.equal(cfg4.dns.strategy, undefined);
      for (const srv of cfg4.dns.servers) {
        assert.equal(srv.strategy, undefined, srv.tag);
      }

      const cfg6 = build(on, smart);
      assert.deepEqual(cfg6.inbounds[0].address, ['10.88.0.2/24', 'fd88:1088::2/126']);
      assert.equal((cfg6.dns.rules ?? []).some((r) => Array.isArray(r.query_type)), false, 'A and AAAA both answered');
      assert.equal(cfg6.inbounds[0].auto_route, false, 'the system VPN owns the routes');
    }

    // Dual stack keeps LAN (private IPv4 and IPv6) direct and the mainland IP list (IPv4 + IPv6) direct.
    const cfg6 = build(on, true);
    assert.ok(cfg6.route.rules.some((r) => r.ip_is_private === true && r.outbound === 'direct'));
    const cnIp = cfg6.route.rule_set.find((rs) => rs.tag === 'lf-cn-ip');
    assert.ok(cnIp !== undefined && cnIp.type === 'local');
    const ipDoc = JSON.parse(fs.readFileSync(path.join(RULES_DIR, 'cn_ip.json'), 'utf8'));
    assert.ok(ipDoc.rules[0].ip_cidr.some((c) => c.includes(':')), 'the pack has IPv6 ranges for the same rule');
    assert.ok(cfg6.route.rules.some((r) => Array.isArray(r.rule_set) && r.rule_set.includes('lf-cn-ip') && r.outbound === 'direct'));
  });

  it('coverage text says what is covered, when a change applies, and what a refusing device means', () => {
    const P = Ipv6Mod.Ipv6TunnelPolicy;
    for (const pref of ['zh-Hans', 'zh-Hant', 'en']) {
      const b = LocaleMod.LocaleManager.getBundle(pref);
      const off = P.describeCoverage(false, 'disabled_ipv4_only', true, false, b);
      assert.equal(off, b.ipv6StateOffNote);
      assert.equal(P.describeCoverage(true, 'enabled_attached', true, true, b), b.ipv6StateOnAttached);
      assert.equal(P.describeCoverage(true, 'unknown', false, false, b), b.ipv6StateOnPending);
      assert.equal(P.describeCoverage(true, 'unsupported_by_device', false, true, b), b.ipv6StateUnsupported);
      // Changed while connected: the running connection keeps its families until the next connect.
      const pendingOn = P.describeCoverage(true, 'disabled_ipv4_only', true, false, b);
      assert.ok(pendingOn.includes(b.ipv6StateReconnectNeeded), pendingOn);
      const pendingOff = P.describeCoverage(false, 'enabled_attached', true, true, b);
      assert.ok(pendingOff.includes(b.ipv6StateReconnectNeeded), pendingOff);
      assert.ok(pendingOff.includes(b.ipv6StateOnAttached), 'disabling does not detach an existing dual-stack session');
      assert.ok(pendingOn.includes(b.ipv6StateOffNote), 'enabling does not upgrade a running IPv4-only session');
      for (const k of ['ipv6Title', 'ipv6Desc', 'ipv6StateOffNote', 'ipv6StateOnAttached', 'ipv6StateOnPending',
        'ipv6StateUnsupported', 'ipv6StateReconnectNeeded', 'ipv6SaveFailed', 'ipv6ToggleA11y']) {
        assert.equal(typeof b[k], 'string', `${pref}.${k}`);
        assert.ok(b[k].length > 0 && !b[k].includes('{'), `${pref}.${k}`);
      }
    }
    const zh = LocaleMod.LocaleManager.getBundle('zh-Hans');
    const en = LocaleMod.LocaleManager.getBundle('en');
    assert.notEqual(zh.ipv6StateOffNote, en.ipv6StateOffNote);
    assert.match(zh.ipv6StateOffNote, /绕过/, 'the IPv4-only boundary is stated, not hidden');
    assert.match(zh.ipv6StateUnsupported, /关闭/, 'a refusing device tells the user what to do');
  });

  it('formal connect passes one opt-in to both TUN and rules without expanding the app scope', async () => {
    const src = readEts('core/ConnectionController.ets');
    const methods = ['public startFormalClientSession(', 'private buildFormalTunConfig(', 'private buildSmartRoutingSelection(']
      .map((name) => sliceBetween(src, name, '\n  }') + '\n  }').join('\n');
    const { ProfileConfigManager } = PcmMod;
    const { SplitTunnelMode } = ProbeModels;
    const Controller = runInNewContext(stripTypeScriptTypes(`(class {\n${methods}\n})`, { mode: 'transform' }),
      { ProfileConfigManager, SplitTunnelMode });
    const ctrl = Object.assign(new Controller(), {
      reconnectPolicy: { setAutoReconnectEnabled() {} },
      rulePackManager: null,
      enqueueOp: (task) => task(),
      startStage2SessionInternal: (_node, _dns, tun, _default, _dry, _recover, _formal, _confirmed, selection) =>
        ({ tun, selection })
    });
    const trusted = Object.freeze(['com.huawei.hmos.browser']);
    const blocked = Object.freeze(['com.example.excluded']);
    const profile = { ...sampleProfile(), server: '192.0.2.8' };
    const dns = ProfileConfigManager.createDefaultDnsPolicy();
    const pack = rulePack();
    for (const mode of [SplitTunnelMode.ALLOW_LIST, SplitTunnelMode.BYPASS_LIST]) {
      const scope = {
        valid: true, mode, trustedApplications: trusted, blockedApplications: blocked,
        routingPolicy: 'overseas_proxy', enabledServiceIds: ['openai_chatgpt_web'],
        userDirectDomains: [], userProxyDomains: []
      };
      // Omit the argument again after a dual-stack session to catch a sticky preference.
      for (const args of [[], [true], [], [false]]) {
        const { tun, selection } = await ctrl.startFormalClientSession(profile, scope, dns, 1400, true, true, true, [], ...args);
        const enabled = args[0] === true;
        assert.equal(tun.acceptIpv6, enabled);
        assert.equal(selection.enableIpv6Rules, enabled);
        assert.equal(tun.tunIpv6AddressCidr, enabled ? 'fd88:1088::2/126' : undefined);
        assert.equal(tun.splitMode, mode);
        assert.deepEqual(tun.splitBundleNames, mode === SplitTunnelMode.ALLOW_LIST ? trusted : blocked);
        assert.deepEqual(selection.enabledServiceIds, scope.enabledServiceIds);
        const mini = ProfileConfigManager.planMiniBoxRun({
          profile, dns, tun, selection, serviceGroups: pack.getServiceGroups(),
          cnDomainsPath: pack.getActiveCnDomainsPath(), cnIpPath: pack.getActiveCnIpPath(),
          hasExtraNodes: false, usesClashGroups: false
        });
        assert.deepEqual(mini.refusals, []);
        assert.equal(ProfileConfigManager.validateIpv6Alignment(enabled, mini.configJson).valid, true);
        const doc = JSON.parse(mini.configJson);
        assert.equal(doc.policy, scope.routingPolicy);
        assert.deepEqual(doc.inbounds[0].address, enabled
          ? ['10.88.0.2/24', 'fd88:1088::2/126'] : ['10.88.0.2/24']);
      }
    }
  });

  it('wiring: IPv4 default, opt-in threaded to the system request, no silent fallback, no reconnect on toggle', () => {
    const ctrl = readEts('core/ConnectionController.ets');
    const formal = sliceBetween(ctrl, 'public startFormalClientSession(', '\n  public ');
    assert.ok(formal.includes('acceptIpv6: false'), 'default stays IPv4 only');
    assert.ok(formal.includes('ProfileConfigManager.planIpv6Session(acceptIpv6)'));
    assert.ok(formal.includes('this.buildSmartRoutingSelection(splitResolution, tunConfig.acceptIpv6 === true)'));
    assert.ok(formal.includes('acceptIpv6: boolean = false'));
    assert.ok(!ctrl.includes('this.ipv6TunnelOptIn'), 'the plan uses a captured per-session preference');
    // Older suites load the controller with a fixed module list: no new file may be imported here.
    assert.ok(!ctrl.includes('Ipv6TunnelPolicy'), 'controller keeps the module closure older suites load');
    // One rule for both: the policy module delegates to the config builder's plan.
    assert.deepEqual(
      Ipv6Mod.Ipv6TunnelPolicy.planSession(true),
      PcmMod.ProfileConfigManager.planIpv6Session(true)
    );
    const internal = sliceBetween(ctrl, 'this.probeService.startFormalVpnSession(', ')\n      : await this.probeService.startStage2VpnSession(');
    assert.ok(internal.includes('tunConfig.acceptIpv6 === true'));

    const probe = readEts('services/SystemProbeService.ets');
    assert.ok(probe.includes('acceptIpv6: false'));
    const startInternal = sliceBetween(probe, 'private async startVpnInternal(', '\n  private ');
    assert.ok(startInternal.includes('acceptIpv6Requested: boolean = false'));
    assert.ok(startInternal.includes('request.acceptIpv6 = acceptIpv6Requested === true && isDefaultRoute && !isProbeSession;'));
    const formalProbe = sliceBetween(probe, 'public async startFormalVpnSession(', '\n  public ');
    assert.ok(formalProbe.includes('acceptIpv6Requested'));

    const ext = readEts('vpn/LinkFlowVpnExtensionAbility.ets');
    assert.equal(ext.split('localConn.create(').length - 1, 1, 'a refused IPv6 config is not retried as IPv4 behind the user');

    const pcm = readEts('core/ProfileConfigManager.ets');
    assert.ok(pcm.includes("query_type: ['AAAA']"));
    assert.ok(!/^import .*Ipv6TunnelPolicy/m.test(pcm), 'config builder keeps the module closure older suites load');

    const index = readEts('pages/Index.ets');
    assert.ok(!index.includes('new Ipv6TunnelSettingsStore'), 'only one persisted opt-in');
    assert.ok(index.includes('Ipv6TunnelPolicy.describeCoverage('));
    assert.ok(index.includes('this.settingsSnap.ipv6DualStackEnabled === true'));
    assert.ok(index.includes('preservedBp.acceptIpv6 === true'), 'failover keeps the active session plan');
    const toggle = sliceBetween(index, 'private handleToggleIpv6DualStack(', '\n  private ');
    assert.ok(toggle.includes('setIpv6DualStackEnabledDetailed(enabled)'));
    assert.ok(!/startFormalClientSession|handleToggleConnection|stopSession/.test(toggle), 'toggling never reconnects');

    const settings = readEts('ui/SettingsTabView.ets');
    assert.ok(settings.includes('onToggleIpv6DualStack: (enabled: boolean) => void = () => {};'));
    assert.ok(!settings.includes('onSetIpv6Tunnel'), 'no second switch');
    const card = sliceBetween(settings, 'Text(this.t().ipv6DualStackTitle)', '.onChange(');
    assert.ok(card.includes('.accessibilityText(this.t().ipv6ToggleA11y)'));
  });
});
