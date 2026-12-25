// Google Play fetches an application in two steps: services.googleapis.cn names a cache near whoever asks, and the cache
// sends the file. A cache in China refuses foreign exits, so a download that starts directly and goes on through the node
// waits for ever. The first name is under .cn, which goes directly as a whole. Its caches must be judged by their address
// then, whatever services are chosen: no list may hold their name. Both cores' documents and the App's preview are checked
// with the lists the App ships. The nodes are synthetic, the caches are named as in public reports.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { after, before, describe, test } from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const ETS = path.join(ROOT, 'app/entry/src/main/ets');
const rules = (name) => JSON.parse(fs.readFileSync(path.join(ROOT, 'app/entry/src/main/resources/rawfile/rules', name), 'utf8'));
const NAMES = rules('cn_domains.json').rules[0];
const RANGES = rules('cn_ip.json').rules[0].ip_cidr;
const services = rules('service_groups.json');
const EVERY_SERVICE = services.groups.flatMap((g) => g.services.map((s) => s.id));

const FIRST = ['services.googleapis.cn', '203.208.40.66'];
const CACHE_IN_CHINA = ['rr4---sn-2x3eenes.xn--ngstr-lra8j.com', '203.208.41.33'];
const CACHE_ABROAD = ['rr1---sn-abcdefgh.xn--ngstr-lra8j.com', '192.0.2.99'];

const FILES = ['/rules/cn_domains.json', '/rules/cn_ip.json'];
const DNS = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'tls', bypassPrivateCidrs: true };
const NODE = { profileId: 'p', label: 'synthetic', protocol: 'trojan', server: '203.0.113.5', serverPort: 443, credential: 'synthetic-password',
  tlsEnabled: true, serverName: 'node.example.test', cipherMethod: '', alterId: 0 };

let dir;
let PCM;
let SRR;
let Models;

function transpile(rel, done) {
  if (done.has(rel)) return;
  done.add(rel);
  const code = fs.readFileSync(path.join(ETS, `${rel}.ets`), 'utf8').replace(/(from\s+['"])(\.[^'"]+)(['"])/g, (_, a, spec, b) => {
    transpile(path.posix.normalize(path.posix.join(path.posix.dirname(rel), spec)), done);
    return `${a}${spec}.mjs${b}`;
  });
  const out = path.join(dir, `${rel}.mjs`);
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, stripTypeScriptTypes(code, { mode: 'transform' }));
}

const selection = (routingPolicy, enabledServiceIds) => ({ routingPolicy, enabledServiceIds, userDirectDomains: [], userProxyDomains: [],
  userDirectExactDomains: [], userProxyExactDomains: [], enableIpv6Rules: false, activeRuleSetDir: '', serviceOutboundAssignments: [] });
const tun = (splitBundleNames) => ({ tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: Models.SplitTunnelMode.ALLOW_LIST, splitBundleNames });

const lists = new Map();
function within(address, ranges = []) {
  if (!lists.has(ranges)) {
    const list = new net.BlockList();
    for (const [base, bits] of ranges.map((r) => r.split('/'))) list.addSubnet(base, Number(bits), net.isIPv6(base) ? 'ipv6' : 'ipv4');
    lists.set(ranges, list);
  }
  return lists.get(ranges).check(address);
}
const covers = ([name, address], names = [], suffixes = [], ranges = []) =>
  names.includes(name) || suffixes.some((s) => name === s || name.endsWith(`.${s}`)) || within(address, ranges);

// The first rule that knows a request by its name or address decides, as in the cores.
const sides = {
  'sing-box': (request, sel, bundles) => {
    const built = PCM.buildSingBoxConfig(NODE, DNS, tun(bundles), sel, services, ...FILES);
    assert.equal(built.valid, true, JSON.stringify(built.validation));
    const { route } = JSON.parse(built.configJson);
    const shipped = { 'lf-cn-domains': [NAMES], 'lf-cn-ip': [{ ip_cidr: RANGES }] };
    const sets = new Map((route.rule_set ?? []).map((set) => [set.tag, shipped[set.tag] ?? set.rules]));
    const knows = (rule) => [rule, ...(rule.rule_set ?? []).flatMap((tag) => sets.get(tag))]
      .some((r) => covers(request, r.domain, r.domain_suffix, r.ip_cidr));
    return route.rules.find((r) => r.outbound && knows(r))?.outbound ?? route.final;
  },
  'mini-box': (request, sel, bundles) => {
    const plan = PCM.planMiniBoxRun({ profile: NODE, dns: DNS, tun: tun(bundles), selection: sel, serviceGroups: services, cnDomainsPath: FILES[0],
      cnIpPath: FILES[1], hasExtraNodes: false, usesClashGroups: false });
    assert.deepEqual(plan.refusals, []);
    const { rules: list, fallback } = JSON.parse(plan.configJson).routing ?? { rules: [], fallback: 'proxy' };
    const shipped = { cn_domains: [NAMES.domain, NAMES.domain_suffix], cn_ip: [[], [], RANGES] };
    return list.find((r) => covers(request, r.domains, r.suffixes, r.cidrs) || (r.rule_set && covers(request, ...shipped[r.rule_set])))?.action ?? fallback;
  },
  // It names no address for a site it knows by no list: "depends on DNS", which is the address at run time.
  'the preview': (request, sel, bundles) => {
    const evaluate = (target) => SRR.evaluateTarget(target, sel, services, NAMES.domain, NAMES.domain_suffix, RANGES,
      SRR.isSimpleSmartScope(Models.SplitTunnelMode.ALLOW_LIST, sel.routingPolicy, bundles));
    const byName = evaluate(request[0]);
    return (byName.priorityLayer === 'fallback_proxy' ? evaluate(request[1]) : byName).outbound;
  }
};

describe('Google Play downloads take one way', () => {
  before(async () => {
    dir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-play-'));
    const done = new Set();
    for (const rel of ['core/ProfileConfigManager', 'common/ProbeModels']) transpile(rel, done);
    const load = (rel) => import(pathToFileURL(path.join(dir, `${rel}.mjs`)).href);
    PCM = (await load('core/ProfileConfigManager')).ProfileConfigManager;
    SRR = (await load('core/SmartRoutingRules')).SmartRoutingRules;
    Models = await load('common/ProbeModels');
  });
  after(() => fs.rmSync(dir, { recursive: true, force: true }));

  for (const [side, way] of Object.entries(sides)) {
    const ways = (...how) => [FIRST, CACHE_IN_CHINA, CACHE_ABROAD].map((request) => way(request, ...how));

    test(`${side}, smart routing: directly to a cache in China, through the node to one abroad`, () => {
      for (const bundles of [SRR.simpleSmartBundles(), ['com.huawei.hmos.browser']]) {
        for (const chosen of [[], ['google_play'], EVERY_SERVICE]) {
          assert.deepEqual(ways(selection('overseas_proxy', chosen), bundles), ['direct', 'direct', 'proxy'], `${bundles.length} apps, ${chosen.length} services`);
        }
      }
    });

    test(`${side}, only the chosen services or everything: both steps alike`, () => {
      for (const chosen of [[], ['google_play'], EVERY_SERVICE]) {
        assert.deepEqual(ways(selection('designated_only', chosen), SRR.simpleSmartBundles()), ['direct', 'direct', 'direct'], `${chosen.length} services`);
      }
      assert.deepEqual(ways(selection('global_proxy', []), SRR.simpleSmartBundles()), ['proxy', 'proxy', 'proxy']);
    });
  }
});
