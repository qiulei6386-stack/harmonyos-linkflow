// mini-box smart routing in the App. One planner (ProfileConfigManager.planMiniBoxRun) builds the document
// for the connect path, automatic recovery, confirmed rebuilds and every pre-check (core choice, switch,
// failover, smart pick, reconnect). It carries the plan MiniBoxRoutingCompiler writes for the same selection,
// service table and fixed-version rule files, and refuses what mini-box cannot run with its reasons (several
// exits, Clash groups, patterns mini-box cannot express): never by switching core, dropping a rule or going
// direct. sing-box stays the default and the three-app scope stays with the extension. Synthetic values only.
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
let Compiler;
let SRR;
let ProbeModels;
let services;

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

// The brace-balanced block that opens at the first `{` at or after `needle`.
function blockAfter(src, needle) {
  const at = src.indexOf(needle);
  assert.ok(at >= 0, `missing: ${needle}`);
  const open = src.indexOf('{', at);
  let depth = 0;
  for (let i = open; i < src.length; i++) {
    if (src[i] === '{') {
      depth += 1;
    } else if (src[i] === '}') {
      depth -= 1;
      if (depth === 0) {
        return src.slice(open, i + 1);
      }
    }
  }
  assert.fail(`unbalanced block after: ${needle}`);
}

const UUID = '6f1e3c2a-9b4d-4e8f-a1c2-3d4e5f607182';
const KEY = Buffer.from(Array.from({ length: 32 }, (_v, i) => i + 1)).toString('base64url');
const DNS = { bootstrapServerIp: '223.5.5.5', remoteDnsServer: '1.1.1.1', remoteDnsType: 'tls', bypassPrivateCidrs: true };
const FILES = { cnDomainsPath: '/data/storage/el2/base/files/rules_v7_cn_domains.json', cnIpPath: '/data/storage/el2/base/files/rules_v7_cn_ip.json' };
const ENABLED = ['google_search', 'google_youtube', 'openai_chatgpt_web', 'openai_api_core'];

function trojan() {
  return {
    profileId: 'p_primary', label: 'synthetic', protocol: 'trojan', server: '203.0.113.5', serverPort: 443,
    credential: 'synthetic-password', tlsEnabled: true, serverName: 'node.example.test', cipherMethod: '', alterId: 0
  };
}

function vless() {
  return {
    profileId: 'p_primary', label: 'synthetic', protocol: 'vless', server: '203.0.113.7', serverPort: 443,
    credential: UUID, tlsEnabled: true, serverName: 'reality.example.test', cipherMethod: '', alterId: 0,
    reality: { publicKey: KEY, shortId: '0123456789abcdef', fingerprint: 'chrome', flow: 'xtls-rprx-vision' }
  };
}

function tun() {
  return { tunAddressCidr: '10.88.0.2/24', mtu: 1400, stack: 'gvisor', splitMode: ProbeModels.SplitTunnelMode.ALLOW_LIST, splitBundleNames: ['com.huawei.hmos.browser'] };
}

function selection(policy, extra = {}) {
  return {
    routingPolicy: policy, enabledServiceIds: ENABLED.slice(), userDirectDomains: ['bank.example'],
    userProxyDomains: ['overseas.qq.com'], userDirectExactDomains: ['translate.google.com'],
    userProxyExactDomains: ['forced.bilibili.com'], enableIpv6Rules: false, activeRuleSetDir: '',
    serviceOutboundAssignments: [], ...extra
  };
}

function runInput(profile, sel, extra = {}) {
  return {
    profile, dns: { ...DNS }, tun: tun(), selection: sel, serviceGroups: services, cnDomainsPath: '', cnIpPath: '',
    hasExtraNodes: false, usesClashGroups: false, ...extra
  };
}

describe('mini-box smart routing entry: one planner for every path', () => {
  before(async () => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-minibox-smart-'));
    const done = new Set();
    for (const entry of ['core/ProfileConfigManager.ets', 'common/ProbeModels.ets']) {
      transpileClosure(entry, tmpDir, done);
    }
    const load = (rel) => import(pathToFileURL(path.join(tmpDir, rel)).href);
    PCM = (await load('core/ProfileConfigManager.mjs')).ProfileConfigManager;
    Compiler = (await load('core/MiniBoxRoutingCompiler.mjs')).MiniBoxRoutingCompiler;
    SRR = (await load('core/SmartRoutingRules.mjs')).SmartRoutingRules;
    ProbeModels = await load('common/ProbeModels.mjs');
    services = SRR.createBuiltinServiceGroups();
  });

  after(() => {
    if (tmpDir) {
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  it('carries the compiler plan for both smart policies, inline or from rule files, Trojan or VLESS', () => {
    let checked = 0;
    for (const policy of ['overseas_proxy', 'designated_only']) {
      for (const files of [{ cnDomainsPath: '', cnIpPath: '' }, FILES]) {
        for (const node of [trojan(), vless()]) {
          const input = runInput(node, selection(policy), files);
          const plan = PCM.planMiniBoxRun(input);
          assert.deepEqual(plan.refusals, [], `${policy} ${node.protocol}`);
          const doc = JSON.parse(plan.configJson);
          assert.equal(doc.linkflow_core, 'mini-box');
          assert.equal(doc.protocol, node.protocol);
          assert.equal(doc.policy, policy);
          const compiled = Compiler.compile({
            selection: input.selection, serviceGroups: services, primaryProfileId: node.profileId,
            bypassPrivateCidrs: DNS.bypassPrivateCidrs, cnDomainsPath: files.cnDomainsPath, cnIpPath: files.cnIpPath,
            hasExtraNodes: false, usesClashGroups: false
          });
          assert.deepEqual(doc.routing, JSON.parse(JSON.stringify(compiled.plan)), `${policy} ${node.protocol}`);
          assert.equal(doc.routing.cn_ip_file, files.cnIpPath);
          // The app scope is not part of the core document: the extension applies it from the split request.
          assert.equal(JSON.stringify(doc).includes('com.huawei'), false);
          checked++;
        }
      }
    }
    assert.equal(checked, 8);
  });

  it('accepts services on the primary node and refuses other exits, groups and patterns with reasons', () => {
    const primaryPin = { serviceOutboundAssignments: [{ serviceId: 'google_youtube', profileId: 'p_primary', profileName: 'Main', outboundTag: 'proxy', dnsServerTag: 'dns-remote' }] };
    assert.deepEqual(PCM.planMiniBoxRun(runInput(trojan(), selection('overseas_proxy', primaryPin))).refusals, []);
    const otherPin = { serviceOutboundAssignments: [{ serviceId: 'google_youtube', profileId: 'p_other', profileName: 'Other', outboundTag: 'proxy-x1', dnsServerTag: 'dns-x1' }] };
    const cases = [
      ['service on another node', runInput(trojan(), selection('overseas_proxy', otherPin)), 'designated_node'],
      ['app bound to another node', runInput(trojan(), selection('overseas_proxy'), { hasExtraNodes: true }), 'extra_nodes'],
      ['Clash group', runInput(trojan(), selection('designated_only'), { usesClashGroups: true }), 'clash_groups'],
      ['name mini-box cannot express', runInput(trojan(), selection('overseas_proxy', { userProxyDomains: ['bad_name.example'] })), 'invalid_domain'],
      ['no service table', runInput(trojan(), selection('overseas_proxy'), { serviceGroups: undefined }), 'service_groups'],
      ['node mini-box cannot run', runInput({ ...vless(), transport: { type: 'ws', path: '/', host: '', serviceName: '' } }, selection('overseas_proxy')), 'node'],
      ['plain DNS', runInput(trojan(), selection('overseas_proxy'), { dns: { ...DNS, remoteDnsType: 'udp' } }), 'dns'],
      ['custom rules in global proxy', runInput(trojan(), selection('global_proxy')), 'custom_rules']
    ];
    for (const [label, input, code] of cases) {
      const plan = PCM.planMiniBoxRun(input);
      assert.equal(plan.configJson, '', label);
      assert.ok(plan.refusals.includes(code), `${label}: ${plan.refusals}`);
      for (const locale of ['zh-Hans', 'zh-Hant', 'en']) {
        const text = PCM.describeMiniBoxRun(plan, locale);
        assert.match(text, /sing-box/, `${label} ${locale}`);
        assert.equal(text.includes(UUID) || text.includes('synthetic-password'), false, `${label} ${locale}: no credential`);
      }
    }
    const patterns = PCM.planMiniBoxRun(cases[3][1]);
    assert.deepEqual(patterns.rejectedPatterns, ['bad_name.example']);
    assert.match(PCM.describeMiniBoxRun(patterns, 'zh-Hans'), /bad_name\.example/);
  });

  it('keeps the global document and the Go contract', () => {
    const plain = selection('global_proxy', { userDirectDomains: [], userProxyDomains: [], userDirectExactDomains: [], userProxyExactDomains: [] });
    for (const node of [trojan(), vless()]) {
      const plan = PCM.planMiniBoxRun(runInput(node, plain));
      assert.deepEqual(plan.refusals, []);
      assert.equal(plan.configJson, PCM.buildMiniBoxConfig(node, { ...DNS }, tun(), plain, false), 'the legacy call gives the same bytes');
      assert.equal(Object.hasOwn(JSON.parse(plan.configJson), 'routing'), false);
    }
    const goSrc = fs.readFileSync(path.join(GO_ENGINE, 'mini_select.go'), 'utf8');
    assert.match(goSrc, /Routing\s+json\.RawMessage `json:"routing"`/);
    const fits = blockAfter(goSrc, 'func miniPolicyFits(r miniRequest) bool');
    assert.match(fits, /case "global_proxy":\s*return len\(r\.Routing\) == 0/);
    assert.match(fits, /case "overseas_proxy", "designated_only":\s*return len\(r\.Routing\) != 0/);
    assert.match(goSrc, /parseMiniRouting\(r\.Routing, readMiniRuleFile\)/);
  });

  it('is the one planner of the connect path and of every pre-check', () => {
    const ctrl = readEts('core/ConnectionController.ets');
    const index = readEts('pages/Index.ets');
    assert.equal(ctrl.includes('buildMiniBoxConfig('), false, 'the controller no longer uses the global-only call');
    assert.equal(index.includes('buildMiniBoxConfig('), false, 'Index no longer uses the global-only call');

    const start = blockAfter(ctrl, 'private async startStage2SessionInternal(');
    const branch = blockAfter(start, 'if (isFormalClient && this.sessionUsesMiniBox === true)');
    assert.match(branch, /ProfileConfigManager\.planMiniBoxRun\(\{/);
    for (const field of ['serviceGroups: svcDoc', 'cnDomainsPath: cnDomainsPath', 'cnIpPath: cnIpPath', 'usesClashGroups: clashGroupPlan !== null']) {
      assert.ok(branch.includes(field), field);
    }
    assert.match(branch, /ProfileConfigManager\.describeMiniBoxRun\(miniPlan, this\.displayLocale\)/);
    assert.doesNotMatch(branch, /buildSingBoxConfig|startFormalVpnSession/, 'a refusal never falls back to sing-box');

    const formal = blockAfter(ctrl, 'public startFormalClientSession(');
    assert.match(formal, /this\.buildFormalTunConfig\(splitResolution, tunMtu, acceptIpv6\)/);
    assert.match(formal, /this\.buildSmartRoutingSelection\(splitResolution, tunConfig\.acceptIpv6 === true\)/);
    const preview = blockAfter(ctrl, 'public previewMiniBoxRun(');
    assert.match(preview, /this\.buildFormalTunConfig\(splitResolution, tunMtu, acceptIpv6\)/);
    assert.match(preview, /this\.buildSmartRoutingSelection\(splitResolution, tunConfig\.acceptIpv6 === true\)/);
    assert.match(preview, /ProfileConfigManager\.planMiniBoxRun\(\{/);

    const check = blockAfter(index, 'private miniCandidateError(');
    assert.match(check, /this\.controller\.previewMiniBoxRun\(/);
    assert.match(check, /ProfileConfigManager\.describeMiniBoxRun\(plan, locale\)/);
    assert.match(check, /NativeCoreAdapter\.checkConfig\(plan\.configJson\)/);
    // Core choice, smart pick before connect, reconnect-apply, switch validation and failover from idle.
    assert.equal(index.split('this.miniCandidateError(').length - 1, 5);
    assert.match(blockAfter(index, 'private miniPickError('), /this\.miniCandidateError\(/);
    const smart = blockAfter(index, 'private rejectUnsupportedSmartChoice(');
    assert.match(smart, /ProfileConfigManager\.miniBoxNodeCompatible\(node\.profile\)/);
  });

  it('keeps the session rule generation through recovery and rebuild, and the rule pack waits for it', () => {
    const ctrl = readEts('core/ConnectionController.ets');
    const start = blockAfter(ctrl, 'private async startStage2SessionInternal(');
    assert.match(start, /this\.resolveSessionRuleSource\(isAutoRecovery \|\| isConfirmedRebuild \|\| preserveRouting\)/);
    assert.doesNotMatch(start, /getActiveCnDomainsPath|getActiveCnIpPath/, 'paths come from the session rule source');
    const resolve = blockAfter(ctrl, 'private resolveSessionRuleSource(');
    assert.match(resolve, /pinGenerationForRunningSession\(kept\.generation\)/);
    assert.match(resolve, /this\.sessionRuleSource = fresh/);
    const holds = blockAfter(ctrl, 'public holdsSessionRuleFiles(): boolean');
    for (const part of ['activeStage2Mode', 'recoveryInProgress', 'pendingAutoRecovery', 'controlledRebuildStopActive',
      'hasPendingConfirmedRebuild()', 'extensionAlive']) {
      assert.ok(holds.includes(part), part);
    }

    const index = readEts('pages/Index.ets');
    assert.equal(index.includes('gateRuleReplacement(this.isConnectionStateBusyForProfileMutation'), false);
    assert.ok(index.split('RulePackUpdate.gateRuleReplacement(this.isRulePackHeldBySession())').length - 1 >= 2,
      'the legacy-file and rollback gates');
    assert.match(blockAfter(index, 'private handleApplyRulePackPreview()'), /this\.isRulePackHeldBySession\(\)/);
    assert.match(blockAfter(index, 'private isRulePackHeldBySession(): boolean'), /this\.controller\.holdsSessionRuleFiles\(\)/);
  });

  it('leaves the app scope and the default core as they were', () => {
    const ctrl = readEts('core/ConnectionController.ets');
    const start = blockAfter(ctrl, 'private async startStage2SessionInternal(');
    // Both cores get the same split request: the core document never carries the app list.
    assert.match(start, /startFormalVpnSession\(\s*tunConfig\.splitMode,\s*tunConfig\.splitBundleNames,/);
    assert.match(start, /runtimeJson = miniJson;/);
    assert.match(ctrl, /private miniBoxChoice: boolean = false;/, 'sing-box unless the user picks mini-box');
  });
});
