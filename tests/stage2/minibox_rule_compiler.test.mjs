// mini-box smart-routing rule compiler (MiniBoxRoutingCompiler.ets).
// The compiled rules must be the sing-box route rules in the same order (built by the real
// buildSingBoxConfig), decide every synthetic target as the preview does, refuse what mini-box cannot run
// instead of approximating it, and reach a connection only through ProfileConfigManager.planMiniBoxRun.
// Synthetic names and documentation addresses only; nothing leaves the process.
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
let MBC;
let Compiler;
let SRR;
let PCM;
let ProbeModels;
let doc;
let ENABLED;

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

const PRIMARY = 'p_main';
const DNS = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'https', bypassPrivateCidrs: true };

function singBoxProfile() {
  return {
    profileId: PRIMARY, label: 'synthetic', protocol: 'vless', server: 'example.invalid', serverPort: 443,
    credential: '00000000-0000-4000-8000-000000000001', tlsEnabled: true, serverName: 'example.invalid',
    cipherMethod: '', alterId: 0,
    reality: { publicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', shortId: '01234567', fingerprint: 'chrome', flow: 'xtls-rprx-vision' }
  };
}

function tun() {
  return { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: [] };
}

function selection(policy, extra = {}) {
  return {
    routingPolicy: policy,
    enabledServiceIds: ENABLED.slice(),
    userDirectDomains: ['bank.example', 'Shop.Example'],
    userProxyDomains: ['overseas.qq.com'],
    userDirectExactDomains: ['translate.google.com'],
    userProxyExactDomains: ['forced.bilibili.com'],
    enableIpv6Rules: true,
    activeRuleSetDir: '',
    serviceOutboundAssignments: [],
    ...extra
  };
}

function input(sel, extra = {}) {
  return {
    selection: sel, serviceGroups: doc, primaryProfileId: PRIMARY, bypassPrivateCidrs: true,
    cnDomainsPath: '', cnIpPath: '', hasExtraNodes: false, usesClashGroups: false, ...extra
  };
}

function shape(action, domains, suffixes, cidrs) {
  const r = { action };
  if (domains && domains.length > 0) {
    r.domains = domains;
  }
  if (suffixes && suffixes.length > 0) {
    r.suffixes = suffixes;
  }
  if (cidrs && cidrs.length > 0) {
    r.cidrs = cidrs;
  }
  return r;
}

// The sing-box route rules after sniff and DNS hijack, with inline rule sets and ip_is_private expanded.
function singBoxRules(configJson) {
  const parsed = JSON.parse(configJson);
  const sets = new Map((parsed.route.rule_set || []).map((r) => [r.tag, r]));
  const out = [];
  for (const r of parsed.route.rules) {
    if (r.action === 'sniff' || r.action === 'hijack-dns') {
      continue;
    }
    assert.ok(r.outbound === 'direct' || r.outbound === 'proxy', `unexpected route rule ${JSON.stringify(r)}`);
    if (r.ip_is_private === true) {
      out.push({ action: r.outbound, cidrs: MBC.MINI_PRIVATE_CIDRS.slice() });
      continue;
    }
    if (Array.isArray(r.rule_set)) {
      assert.equal(r.rule_set.length, 1);
      const rs = sets.get(r.rule_set[0]);
      if (rs.type === 'local') {
        out.push({ action: r.outbound, file: rs.path });
        continue;
      }
      assert.equal(rs.rules.length, 1);
      out.push(shape(r.outbound, rs.rules[0].domain, rs.rules[0].domain_suffix, rs.rules[0].ip_cidr));
      continue;
    }
    out.push(shape(r.outbound, r.domain, r.domain_suffix, r.ip_cidr));
  }
  return { rules: out, final: parsed.route.final };
}

function miniRules(plan) {
  return plan.rules.map((r) => {
    if (r.rule_set === 'cn_domains') {
      return { action: r.action, file: plan.cn_domains_file };
    }
    if (r.rule_set === 'cn_ip') {
      return { action: r.action, file: plan.cn_ip_file };
    }
    return shape(r.action, r.domains, r.suffixes, r.cidrs);
  });
}

// IPv4-mapped IPv6 is matched as IPv4, as the mini-box engine unmaps addresses before deciding.
function unmap(t) {
  if (SRR.parseIpv4ToUint32(t) !== null) {
    return t;
  }
  const w = SRR.expandIpv6ToWords(t);
  if (w === null) {
    return null;
  }
  if (w.slice(0, 5).every((x) => x === 0) && w[5] === 0xffff) {
    return [w[6] >>> 8, w[6] & 255, w[7] >>> 8, w[7] & 255].join('.');
  }
  return t;
}

// Mirrors policy.Table.Decide in core/mini-box for one target, a name or an address: the first rule that
// matches the name (exact, or suffix including the apex) or the address (prefix) decides.
function decide(plan, target) {
  const t = target.trim().toLowerCase().replace(/\.+$/, '');
  const ip = unmap(t);
  for (const r of plan.rules) {
    let domains = r.domains || [];
    let suffixes = r.suffixes || [];
    let cidrs = r.cidrs || [];
    if (r.rule_set === 'cn_domains') {
      domains = [];
      suffixes = CN_SUFFIXES;
    }
    if (r.rule_set === 'cn_ip') {
      cidrs = CN_CIDRS;
    }
    if (ip === null && (domains.includes(t) || suffixes.some((s) => t === s || t.endsWith(`.${s}`)))) {
      return r.action;
    }
    if (ip !== null && SRR.matchesAnyCidr(ip, cidrs)) {
      return r.action;
    }
  }
  return plan.fallback;
}

let CN_SUFFIXES = [];
let CN_CIDRS = [];

const NAMES = [
  'www.google.com', 'Translate.Google.com.', 'photos.google.com', 'www.youtube.com', 'm.youtube.com',
  'rr3---sn-a5mekn6r.googlevideo.com', 'i.ytimg.com', 'chatgpt.com', 'api.openai.com', 'cdn.oaistatic.com',
  'www.bilibili.com', 'forced.bilibili.com', 'a.forced.bilibili.com', 'www.bank.example', 'shop.example',
  'a.overseas.qq.com', 'www.qq.com', 'printer.local', 'router.lan', 'unknown-site.example', 'example.cn',
  'xn--fiqs8s', 'dns.google', 'telegram.org', 'web.whatsapp.com'
];
const ADDRESSES = [
  '8.8.8.8', '8.8.4.4', '91.108.4.10', '149.154.167.99', '10.1.2.3', '192.168.1.1', '127.0.0.1',
  '169.254.1.1', '224.0.0.251', '0.0.0.0', '172.16.0.1', '172.32.0.1', '100.64.0.1', '114.114.114.114',
  '1.1.1.1', '203.0.113.9', 'fe80::1', 'fd00::1', 'ff02::1', '::1', '::', '2400:3200::1',
  '2001:4860:4860::8888', '2001:db8::1', '::ffff:10.0.0.1', '::ffff:8.8.8.8'
];
const MUST_PROXY = ['www.google.com', 'www.youtube.com', 'rr3---sn-a5mekn6r.googlevideo.com', 'chatgpt.com', 'api.openai.com', 'forced.bilibili.com'];

// Plans for the Go parser's tests (core/linkflow-singbox/pkg/engine/testdata/mini_routing). A small
// synthetic catalog keeps them independent of rule-pack updates; device paths stand for the bundled pack.
const FIXTURE_DIR = path.join(REPO_ROOT, 'core', 'linkflow-singbox', 'pkg', 'engine', 'testdata', 'mini_routing');
const DEVICE_RULES = '/data/storage/el2/base/files/rules';

function syntheticCatalog() {
  const svc = (id, domains, domainSuffixes, ipCidrs) => ({
    id, groupId: 'g_synthetic', titleZh: id, subtitleZh: '', iconKey: '', accessForm: 'web_or_shared_container',
    domains, domainSuffixes, ipCidrs, dependencyServiceIds: [], sharedCdnNoteZh: ''
  });
  return {
    schemaVersion: 1, packVersion: 'synthetic',
    groups: [{
      id: 'g_synthetic', titleZh: 'synthetic', subtitleZh: '', iconKey: '', category: 'synthetic',
      requiresSharedContainerNotice: false, sharedContainerNoticeZh: '',
      services: [
        svc('svc_google', ['yt3.googleusercontent.com'], ['google.com', 'gstatic.com', 'googleapis.com'], []),
        svc('svc_youtube', [], ['youtube.com', 'googlevideo.com', 'ytimg.com'], []),
        svc('svc_openai', ['chatgpt.com'], ['openai.com', 'oaistatic.com'], []),
        svc('svc_dns', [], [], ['8.8.8.8/32', '2001:4860:4860::8888/128'])
      ]
    }]
  };
}

function fixturePlans() {
  const catalog = syntheticCatalog();
  const enabled = { enabledServiceIds: ['svc_google', 'svc_youtube', 'svc_openai', 'svc_dns'] };
  const files = { cnDomainsPath: `${DEVICE_RULES}/cn_domains.json`, cnIpPath: `${DEVICE_RULES}/cn_ip.json` };
  const plan = (policy, extra) => {
    const res = Compiler.compile({ ...input(selection(policy, enabled), extra), serviceGroups: catalog });
    assert.deepEqual(res.refusals, [], policy);
    return res.plan;
  };
  return {
    'overseas_inline.json': plan('overseas_proxy', {}),
    'designated_inline.json': plan('designated_only', {}),
    'global.json': plan('global_proxy', {}),
    'overseas_files.json': plan('overseas_proxy', files),
    'designated_files.json': plan('designated_only', files)
  };
}

describe('mini-box smart-routing rule compiler (entry closed)', () => {
  before(async () => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-minibox-rules-'));
    const done = new Set();
    for (const entry of ['core/MiniBoxRoutingCompiler.ets', 'core/ProfileConfigManager.ets', 'common/ProbeModels.ets']) {
      transpileClosure(entry, tmpDir, done);
    }
    const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
    MBC = await load('core/MiniBoxRoutingCompiler.mjs');
    Compiler = MBC.MiniBoxRoutingCompiler;
    const SRRMod = await load('core/SmartRoutingRules.mjs');
    SRR = SRRMod.SmartRoutingRules;
    CN_SUFFIXES = SRRMod.FALLBACK_CORE_CN_SUFFIXES.slice();
    CN_CIDRS = SRRMod.FALLBACK_CORE_CN_CIDRS.slice();
    PCM = (await load('core/ProfileConfigManager.mjs')).ProfileConfigManager;
    ProbeModels = await load('common/ProbeModels.mjs');
    doc = SRR.createBuiltinServiceGroups();
    const withCidrs = doc.groups.flatMap((g) => g.services).filter((s) => s.ipCidrs.length > 0).map((s) => s.id);
    assert.ok(withCidrs.length > 0, 'the built-in catalog has services with address ranges');
    ENABLED = ['google_search', 'google_youtube', 'openai_chatgpt_web', 'openai_api_core', ...withCidrs];
  });

  after(() => {
    if (tmpDir) {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('emits the sing-box route rules in the same order, for every policy and rule-pack source', () => {
    const pinnedToPrimary = { serviceOutboundAssignments: [{ serviceId: 'google_youtube', profileId: PRIMARY, profileName: 'Main', outboundTag: 'proxy', dnsServerTag: 'dns-remote' }] };
    const filePaths = ['/data/storage/el2/base/rules/cn_domains.json', '/data/storage/el2/base/rules/cn_ip.json'];
    let compared = 0;
    for (const policy of ['overseas_proxy', 'designated_only', 'global_proxy']) {
      for (const [cnDomains, cnIp] of [['', ''], filePaths]) {
        for (const variant of [{}, pinnedToPrimary]) {
          for (const bypass of [true, false]) {
            const sel = selection(policy, variant);
            const built = PCM.buildSingBoxConfig(singBoxProfile(), { ...DNS, bypassPrivateCidrs: bypass }, tun(), sel, doc, cnDomains, cnIp, [], undefined);
            assert.equal(built.valid, true, JSON.stringify(built.validation));
            const sb = singBoxRules(built.configJson);
            const res = Compiler.compile(input(sel, { cnDomainsPath: cnDomains, cnIpPath: cnIp, bypassPrivateCidrs: bypass }));
            const label = `${policy} files=${cnDomains !== ''} pinned=${variant !== pinnedToPrimary ? 'no' : 'primary'} private=${bypass}`;
            assert.deepEqual(res.refusals, [], label);
            assert.deepEqual(miniRules(res.plan), sb.rules, label);
            assert.equal(res.plan.fallback, sb.final, label);
            assert.equal(res.plan.policy, policy, label);
            assert.equal(res.plan.block_unnamed_direct_quic, policy === 'designated_only', label);
            assert.equal(res.plan.cn_domains_file, policy === 'global_proxy' ? '' : cnDomains, label);
            compared++;
          }
        }
      }
    }
    assert.equal(compared, 24);
  });

  it('decides every synthetic name and address as the preview does, and keeps must-proxy names on the node', () => {
    for (const policy of ['overseas_proxy', 'designated_only', 'global_proxy']) {
      const sel = selection(policy);
      const { plan } = Compiler.compile(input(sel));
      for (const target of [...NAMES, ...ADDRESSES]) {
        if (unmap(target) !== target && SRR.parseIpv4ToUint32(target) === null && unmap(target) !== null) {
          // The engine unmaps IPv4-mapped IPv6 before every match; the preview unmaps only for its private
          // layer. Such addresses are not TUN destinations, so they are checked against IPv4 instead.
          assert.equal(decide(plan, target), decide(plan, unmap(target)), `${policy} ${target} is matched as IPv4`);
          continue;
        }
        const preview = SRR.evaluateTarget(target, sel, doc);
        assert.equal(decide(plan, target), preview.outbound, `${policy} ${target} (${preview.priorityLayer})`);
      }
      for (const name of MUST_PROXY) {
        assert.equal(decide(plan, name), 'proxy', `${policy}: ${name} must use the node`);
      }
      assert.equal(decide(plan, 'Translate.Google.com.'), 'direct', `${policy}: the user's exact direct exception wins`);
      assert.equal(decide(plan, '203.0.113.9'), policy === 'designated_only' ? 'direct' : 'proxy', `${policy}: unmatched address`);
    }
  });

  it('refuses what mini-box cannot run, with the reasons, instead of approximating', () => {
    const base = selection('overseas_proxy');
    const cases = [
      [input(base, { hasExtraNodes: true }), ['extra_nodes']],
      [input(base, { usesClashGroups: true }), ['clash_groups']],
      [input(selection('designated_only', {
        serviceOutboundAssignments: [{ serviceId: 'google_youtube', profileId: 'p_other', profileName: 'Other', outboundTag: 'proxy_node_x', dnsServerTag: 'dns-remote-x' }]
      })), ['designated_node']],
      [input(base, { hasExtraNodes: true, usesClashGroups: true }), ['clash_groups', 'extra_nodes']]
    ];
    for (const [inp, want] of cases) {
      const res = Compiler.compile(inp);
      assert.equal(res.plan, null);
      assert.deepEqual(res.refusals, want);
    }

    const badNames = selection('overseas_proxy', { userDirectDomains: ['bad_name.example', '*.wild.example', '中文.example', '123.456', 'fine.example'] });
    const named = Compiler.compile(input(badNames));
    assert.equal(named.plan, null);
    assert.deepEqual(named.refusals, ['invalid_domain']);
    assert.deepEqual([...named.rejectedPatterns].sort(), ['*.wild.example', '123.456', 'bad_name.example', '中文.example'].sort());

    const custom = JSON.parse(JSON.stringify(doc));
    const ranged = custom.groups.flatMap((g) => g.services).find((s) => s.ipCidrs.length > 0);
    ranged.ipCidrs.push('not-a-cidr', '10.0.0.0/33', '2001:db8::/129');
    const cidrRes = Compiler.compile({ ...input(selection('overseas_proxy', { enabledServiceIds: [ranged.id] })), serviceGroups: custom });
    assert.equal(cidrRes.plan, null);
    assert.deepEqual(cidrRes.refusals, ['invalid_cidr']);
    assert.deepEqual([...cidrRes.rejectedPatterns].sort(), ['10.0.0.0/33', '2001:db8::/129', 'not-a-cidr']);
  });

  it('normalizes names and ranges exactly as mini-box policy accepts them', () => {
    const names = [
      ['Example.COM.', false, 'example.com'], ['.suffix.example', true, 'suffix.example'], ['xn--fiqs8s', true, 'xn--fiqs8s'],
      ['163.com', true, '163.com'], ['a-b.example', false, 'a-b.example'], [`${'a'.repeat(63)}.example`, false, `${'a'.repeat(63)}.example`],
      ['a_b.example', false, ''], ['-a.example', false, ''], ['a-.example', false, ''], ['123.456', true, ''],
      ['a..example', false, ''], [`${'a'.repeat(64)}.example`, false, ''], [`${'a.'.repeat(126)}ab`, false, ''], ['', true, ''],
      ['*.example', true, ''], ['中文.example', false, '']
    ];
    for (const [raw, suffix, want] of names) {
      assert.equal(Compiler.miniName(raw, suffix), want, `${raw} (suffix ${suffix})`);
    }
    const ranges = [
      ['10.1.2.3/8', '10.0.0.0/8'], ['8.8.8.8', '8.8.8.8/32'], ['0.0.0.0/0', '0.0.0.0/0'], ['192.168.7.9/24', '192.168.7.0/24'],
      ['2001:db8::1/32', '2001:db8::/32'], ['2001:0DB8:0000::/48', '2001:db8::/48'], ['2001:4860:4860::8888/128', '2001:4860:4860::8888/128'],
      ['::/0', '::/0'], ['::1', '::1/128'], ['fe80::1/10', 'fe80::/10'], ['2001:db8:0:0:1:0:0:1/128', '2001:db8::1:0:0:1/128'],
      ['::ffff:1.2.3.4/128', '::ffff:102:304/128'], ['2408:8000::/20', '2408:8000::/20'], ['240e::/18', '240e::/18'],
      ['300.1.1.1/8', ''], ['10.0.0.0/33', ''], ['10.0.0.0/08', ''], ['fe80::1%eth0/64', ''], ['1.2.3/24', ''],
      ['example.com/24', ''], ['2001:db8::/129', ''], ['/24', ''], ['10.0.0.0/', '']
    ];
    for (const [raw, want] of ranges) {
      assert.equal(Compiler.miniPrefix(raw), want, raw);
    }
    // Every built-in domestic and service range is already a masked prefix: nothing is rewritten.
    for (const cidr of [...CN_CIDRS, ...doc.groups.flatMap((g) => g.services).flatMap((s) => s.ipCidrs)]) {
      assert.equal(Compiler.miniPrefix(cidr), cidr, cidr);
    }
  });

  it('spells out sing-box ip_is_private with the same set the preview uses', () => {
    for (const ip of ADDRESSES) {
      assert.equal(SRR.matchesAnyCidr(unmap(ip), MBC.MINI_PRIVATE_CIDRS), SRR.isPrivateIp(ip), ip);
    }
  });

  it('keeps the Go parser fixtures current (UPDATE_MINIBOX_FIXTURES=1 rewrites them)', () => {
    const plans = fixturePlans();
    if (process.env.UPDATE_MINIBOX_FIXTURES === '1') {
      fs.mkdirSync(FIXTURE_DIR, { recursive: true });
      for (const [name, plan] of Object.entries(plans)) {
        fs.writeFileSync(path.join(FIXTURE_DIR, name), `${JSON.stringify(plan, null, 2)}\n`, 'utf8');
      }
    }
    for (const [name, plan] of Object.entries(plans)) {
      const onDisk = JSON.parse(fs.readFileSync(path.join(FIXTURE_DIR, name), 'utf8'));
      assert.deepEqual(onDisk, JSON.parse(JSON.stringify(plan)), `${name} is stale: rerun with UPDATE_MINIBOX_FIXTURES=1`);
    }
    assert.deepEqual(fs.readdirSync(FIXTURE_DIR).sort(), Object.keys(plans).sort());
  });

  it('is pure: the same input gives the same plan and is not modified', () => {
    const sel = selection('designated_only', { userProxyDomains: ['b.example', 'a.example', 'A.example'] });
    const before = JSON.stringify(sel);
    const first = JSON.stringify(Compiler.compile(input(sel)));
    const second = JSON.stringify(Compiler.compile(input(sel)));
    assert.equal(first, second);
    assert.equal(JSON.stringify(sel), before);
  });

  it('reaches the connect path only through the mini-box planner', () => {
    const trojan = {
      profileId: 'p_trojan', label: 'synthetic', protocol: 'trojan', server: '203.0.113.5', serverPort: 443,
      credential: 'synthetic-password', tlsEnabled: true, serverName: 'node.example.test', cipherMethod: '', alterId: 0
    };
    const tlsDns = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'tls', bypassPrivateCidrs: true };
    const plain = (policy) => ({ ...selection(policy), userDirectDomains: [], userProxyDomains: [], userDirectExactDomains: [], userProxyExactDomains: [] });
    assert.equal(PCM.miniBoxCompatible(trojan, 'global_proxy', 1400, false), true);
    for (const policy of ['overseas_proxy', 'designated_only']) {
      assert.equal(PCM.miniBoxCompatible(trojan, policy, 1400, false), false, policy);
      assert.equal(PCM.buildMiniBoxConfig(trojan, tlsDns, tun(), plain(policy), false), '', policy);
    }
    assert.match(PCM.buildMiniBoxConfig(trojan, tlsDns, tun(), plain('global_proxy'), false), /"linkflow_core":"mini-box"/);
    // The legacy calls above keep their global-only answer. Plans reach a connection only through
    // ProfileConfigManager.planMiniBoxRun (minibox_smart_routing_entry.test.mjs covers its wiring).
    const users = [];
    const walk = (dir) => {
      for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
        const full = path.join(dir, entry.name);
        if (entry.isDirectory()) {
          walk(full);
        } else if (entry.name.endsWith('.ets') && entry.name !== 'MiniBoxRoutingCompiler.ets' &&
          fs.readFileSync(full, 'utf8').includes('MiniBoxRoutingCompiler')) {
          users.push(path.relative(ETS_ROOT, full));
        }
      }
    };
    walk(ETS_ROOT);
    assert.deepEqual(users.map((u) => u.split(path.sep).join('/')), ['core/ProfileConfigManager.ets'],
      'only the mini-box planner compiles plans');
  });
});
