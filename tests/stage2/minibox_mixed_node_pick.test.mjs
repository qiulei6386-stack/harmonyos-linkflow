// Mixed subscriptions and mini-box node selection (item 1 of the 12-21 16:25 task list).
// 30 synthetic records with equally fresh tunnel-verified results: Trojan over gRPC 20 ms first (mini-box cannot
// run it), Trojan 45 ms second, the current node Trojan 180 ms. Before the fix the pick before connect checked
// only the first place and stayed at 180 ms (MiniBox-1625.local.review/reproduction-before.txt). Now:
// - mini-box rules misfits out by saved metadata (no parameter read, no port test), then checks the fastest
//   remaining candidates one at a time; a node refused on its own hands over to the next, a plan refused for
//   every node stops at once, and at most SMART_MAX_RUNNABLE_CHECKS candidates are read;
// - sing-box results, the pin, the 15 ms hysteresis, evidence tiers and expiry stay as they were;
// - the pick before connect (the real Index block, cut at the same places as the external reproduction
//   script), the global smart pick, the group pick, the switch while connected and failover all follow it.
// Synthetic records and stubs only: no device, vault, socket or real node.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { after, before, describe, it } from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { stripTypeScriptTypes } from 'node:module';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, '..', '..');
const ETS_ROOT = path.join(REPO_ROOT, 'app', 'entry', 'src', 'main', 'ets');

function readEts(rel) {
  return fs.readFileSync(path.join(ETS_ROOT, rel), 'utf8');
}

function transpileFile(relPath, outDir, visited) {
  const norm = relPath.replace(/\\/g, '/').replace(/\.ets$/, '');
  if (visited.has(norm)) return;
  visited.add(norm);
  let code = fs.readFileSync(path.join(ETS_ROOT, `${norm}.ets`), 'utf8');
  code = code.replace(/(from\s+['"])(\.[^'"]+)(['"])/g, (_, pre, spec, post) => {
    transpileFile(path.posix.normalize(path.posix.join(path.posix.dirname(norm), spec)), outDir, visited);
    return `${pre}${spec}.mjs${post}`;
  });
  const dst = path.join(outDir, `${norm}.mjs`);
  fs.mkdirSync(path.dirname(dst), { recursive: true });
  fs.writeFileSync(dst, stripTypeScriptTypes(code, { mode: 'transform' }), 'utf8');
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

class MemoryStorage {
  constructor() { this.files = new Map(); }
  readText(key) { return this.files.has(key) ? this.files.get(key) : null; }
  writeTextAtomic(key, content) { this.files.set(key, content); return true; }
  remove(key) { this.files.delete(key); return true; }
  exists(key) { return this.files.has(key); }
}

let tmpDir;
let SNS;
let PCM;
let FNP;
let ProfileStore;
let SMART_MAX_RUNNABLE_CHECKS;
let SmartNodeSelectionCoordinator;

const NOW = 1_770_000_000_000;
const UUID = '6f1e3c2a-9b4d-4e8f-a1c2-3d4e5f607182';
const KEY = Buffer.from(Array.from({ length: 32 }, (_v, i) => i + 1)).toString('base64url');

function mkMeta(id, overrides = {}) {
  return {
    profileId: id, name: id, regionTag: 'HK', protocol: 'trojan', maskedServer: '192.0.x.x', serverPort: 443,
    tlsEnabled: true, hasReality: false, utlsFingerprint: '', flow: '', cipherMethod: '', alterId: 0,
    dedupHash: `h_${id}`, sourceId: 'sub_1', sourceKind: 'https_subscription', createdAtMs: 1000, updatedAtMs: 1000,
    lastUsedAtMs: 1000, lastVerifiedLatencyMs: -1, lastVerifiedCheckedAtMs: 0, lastLatencyCheckedAtMs: 0,
    lastLatencyReachable: null, lastLatencySource: undefined, lastTcpLatencyMs: -1, lastTcpCheckedAtMs: 0,
    lastTcpReachable: null, lastTcpTimedOut: false, ...overrides
  };
}

function verified(ms, ageMs = 2000) {
  return {
    lastVerifiedLatencyMs: ms, lastVerifiedCheckedAtMs: NOW - ageMs, lastLatencyCheckedAtMs: NOW - ageMs,
    lastLatencyReachable: true, lastLatencySource: 'tunnel_verified'
  };
}

// One synthetic node: the saved metadata and the full parameters a check would read.
// 'trojan-grpc' is a node only sing-box runs, and its saved record says so.
function node(index, kind, ms, extra = {}) {
  const grpc = kind === 'trojan-grpc';
  const protocol = grpc ? 'trojan' : kind;
  const profileId = `N${String(index).padStart(2, '0')}`;
  const profile = {
    profileId, label: profileId, protocol, server: extra.server ?? '192.0.2.1', serverName: 'test.example',
    serverPort: 443, tlsEnabled: true, credential: 'synthetic-only', cipherMethod: '', alterId: 0,
    ...(grpc ? { transport: { type: 'grpc', path: '', host: '', serviceName: 'svc' } } : {})
  };
  return { profile, meta: mkMeta(profileId, { protocol, transportType: grpc ? 'grpc' : undefined, ...verified(ms, extra.ageMs) }) };
}

// The reproduction set: N01 Trojan over gRPC 20 ms, N02 Trojan 45 ms, N03..N29 Trojan 62..88 ms, N30 Trojan 180 ms.
function mixed30(edit = () => {}) {
  const list = Array.from({ length: 30 }, (_v, i) => {
    const ms = i === 0 ? 20 : i === 1 ? 45 : i === 29 ? 180 : 60 + i;
    return node(i + 1, i === 0 ? 'trojan-grpc' : 'trojan', ms);
  });
  list.forEach(edit);
  return list;
}

// A check like Index.miniPickError: the real node predicate, or a plan refusal for every node.
function checker(list, opts = {}) {
  const byId = new Map(list.map((x) => [x.profile.profileId, x]));
  const checked = [];
  const check = (id, verdict) => {
    checked.push(id);
    if (opts.planReason) {
      if (verdict) verdict.planRefused = true;
      return opts.planReason;
    }
    return PCM.miniBoxNodeCompatible(byId.get(id).profile) ? '' : 'mini-box refuses this node';
  };
  return { check, checked };
}

// The real pick-before-connect block of Index.handleToggleConnection, cut where the external script cuts it.
function prePickBlock() {
  const src = readEts('pages/Index.ets');
  const a = 'const clashGroupModeActive: boolean = this.hasActiveClashRoutingGroup();\n      if (\n        !clashGroupModeActive &&\n        this.settingsSnap.smartFastestAutoOnManualConnect';
  const b = 'const resolved: ResolvedProfileResult = this.profileStore.resolveSelectedProfileForConnect();';
  const i = src.indexOf(a);
  const j = src.indexOf(b, i + 1);
  assert.ok(i >= 0 && j > i, 'the pick before connect is where the reproduction script reads it');
  return new Function('SmartNodeSelector', 'Date', stripTypeScriptTypes(src.slice(i, j), { mode: 'transform' }));
}

function runPrePick(list, { mini, pinned = false, current = 'N30', planReason = '' }) {
  const connect = prePickBlock();
  let selected = current;
  const { check, checked } = checker(list, { planReason });
  const ctx = {
    hasActiveClashRoutingGroup: () => false,
    settingsSnap: { smartFastestAutoOnManualConnect: true, useMiniBox: mini },
    failoverSettings: { pinned },
    collectDedicatedBindingProfileIds: () => [],
    refreshProfilesView() {},
    refreshNodeFailoverLists() {},
    profileStore: {
      listProfiles: () => list.map((x) => x.meta),
      getSelectedProfileId: () => selected,
      selectProfile(id) { selected = id; return true; }
    },
    miniPickError: check
  };
  connect.call(ctx, SNS, { now: () => NOW });
  return { selected, checked };
}

function gate(list, opts) {
  const c = checker(list, opts);
  return { gate: SNS.miniBoxGate(c.check), checked: c.checked };
}

function pick(list, current, g, freshVerifiedOnly = false) {
  return SNS.selectBestRunnableNode(list.map((x) => x.meta), current, false, [], NOW, g, freshVerifiedOnly);
}

describe('mini-box mixed subscription: the fastest node it can run', () => {
  before(async () => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'linkflow-mixed-pick-'));
    const visited = new Set();
    for (const rel of ['core/SmartNodeSelector', 'core/ProfileConfigManager', 'core/FastestNodePicker', 'core/ProfileStore']) {
      transpileFile(rel, tmpDir, visited);
    }
    const load = (rel) => import(pathToFileURL(path.join(tmpDir, `${rel}.mjs`)).href);
    const sel = await load('core/SmartNodeSelector');
    SNS = sel.SmartNodeSelector;
    SMART_MAX_RUNNABLE_CHECKS = sel.SMART_MAX_RUNNABLE_CHECKS;
    SmartNodeSelectionCoordinator = sel.SmartNodeSelectionCoordinator;
    PCM = (await load('core/ProfileConfigManager')).ProfileConfigManager;
    FNP = (await load('core/FastestNodePicker')).FastestNodePicker;
    ProfileStore = (await load('core/ProfileStore')).ProfileStore;
  });

  after(() => {
    if (tmpDir) fs.rmSync(tmpDir, { recursive: true, force: true });
  });

  it('pick before connect: mini-box takes Trojan 45 ms, sing-box Trojan over gRPC 20 ms, a pin keeps 180 ms', () => {
    const list = mixed30();
    const mini = runPrePick(list, { mini: true });
    assert.equal(mini.selected, 'N02', 'not left at N30 (180 ms)');
    assert.deepEqual(mini.checked, ['N02'], 'ruled out by its saved transport: never read');
    const compatibleOnly = runPrePick(list.filter((x) => x.profile.transport === undefined), { mini: true });
    assert.equal(compatibleOnly.selected, 'N02');
    const sing = runPrePick(list, { mini: false });
    assert.equal(sing.selected, 'N01', 'sing-box runs Trojan over gRPC: its result is unchanged');
    assert.deepEqual(sing.checked, []);
    const pinned = runPrePick(list, { mini: true, pinned: true });
    assert.equal(pinned.selected, 'N30');
    assert.deepEqual(pinned.checked, []);
  });

  it('reads the next candidates one at a time, in quality order, and stops at the first that runs', () => {
    // N02 and N03 have an IPv6 server, which mini-box does not reach yet: only the full check can tell.
    const list = mixed30((x) => {
      if (x.profile.profileId === 'N02' || x.profile.profileId === 'N03') x.profile.server = '2001:db8::1';
    });
    const res = runPrePick(list, { mini: true });
    assert.equal(res.selected, 'N04', 'N04 (63 ms) is the fastest node mini-box can run');
    assert.deepEqual(res.checked, ['N02', 'N03', 'N04']);
  });

  it('all incompatible, only one runnable, a plan refused for every node, and the check cap', () => {
    const allMisfits = Array.from({ length: 30 }, (_v, i) => node(i + 1, 'trojan-grpc', 20 + i));
    const none = gate(allMisfits);
    const d = pick(allMisfits, 'N30', none.gate);
    assert.equal(d.ok, false);
    assert.equal(d.blockedReasonCode, 'NONE_RUNNABLE');
    assert.equal(d.ruledOutByMetaCount, 30);
    assert.deepEqual(none.checked, [], 'nothing is read when the metadata rules everything out');
    assert.equal(runPrePick(allMisfits, { mini: true }).selected, 'N30', 'the current choice stays');

    const oneRunnable = Array.from({ length: 30 }, (_v, i) => node(i + 1, i === 14 ? 'trojan' : 'trojan-grpc', 20 + i * 5));
    const one = runPrePick(oneRunnable, { mini: true, current: 'N01' });
    assert.equal(one.selected, 'N15', 'the only node mini-box can run, slower than the others');
    assert.deepEqual(one.checked, ['N15']);

    const refused = runPrePick(mixed30(), { mini: true, planReason: 'mini-box: finish the routing settings first' });
    assert.equal(refused.selected, 'N30', 'a plan refusal changes nothing');
    assert.deepEqual(refused.checked, ['N02'], 'and stops after the first check');
    const plan = gate(mixed30(), { planReason: 'plan' });
    const pd = pick(mixed30(), 'N30', plan.gate);
    assert.equal(pd.blockedReasonCode, 'PLAN_REFUSED');
    assert.equal(pd.refusalReason, 'plan');

    // Ten Trojan nodes with an IPv6 server (refused when checked) ahead of a runnable one.
    const capped = mixed30((x) => {
      const n = Number(x.profile.profileId.slice(1));
      if (n >= 2 && n <= 11) x.profile.server = '2001:db8::1';
    });
    const cap = gate(capped);
    const cd = pick(capped, 'N30', cap.gate);
    assert.equal(cd.blockedReasonCode, 'NONE_RUNNABLE');
    assert.equal(cap.checked.length, SMART_MAX_RUNNABLE_CHECKS, 'never a sweep through every saved credential');
    assert.ok(!cap.checked.includes('N12'));
  });

  it('keeps the 15 ms hysteresis, the evidence tiers, expiry and the sing-box result', () => {
    // Current Trojan 55 ms against Trojan 45 ms: within 15 ms, the current node stays (checked, kept).
    const close = mixed30((x) => {
      if (x.profile.profileId === 'N30') Object.assign(x.meta, verified(55));
    });
    const h = gate(close);
    const hd = pick(close, 'N30', h.gate);
    assert.equal(hd.recommendedProfileId, 'N30');
    assert.equal(hd.alreadyOptimal, true);
    assert.deepEqual(h.checked, ['N30']);

    // Records older than the fresh window: the pick before connect takes none and reads none.
    const stale = mixed30((x) => Object.assign(x.meta, verified(x.meta.lastVerifiedLatencyMs, 2 * 3600_000)));
    const s = runPrePick(stale, { mini: true });
    assert.equal(s.selected, 'N30');
    assert.deepEqual(s.checked, []);

    // A fresh port check never outranks a fresh tunnel-verified result.
    const tiers = [
      node(1, 'trojan', 70),
      { ...node(2, 'trojan', 0), meta: mkMeta('N02', { lastTcpLatencyMs: 30, lastTcpCheckedAtMs: NOW - 1000, lastTcpReachable: true }) }
    ];
    assert.equal(pick(tiers, '', gate(tiers).gate).recommendedProfileId, 'N01');

    // Without a gate the result is selectBestNode's, field for field.
    for (const set of [mixed30(), close, stale, tiers]) {
      const metas = set.map((x) => x.meta);
      assert.deepEqual(SNS.selectBestRunnableNode(metas, 'N30', false, ['N05'], NOW, null),
        SNS.selectBestNode(metas, 'N30', false, ['N05'], NOW));
    }
  });

  it('sees a scope or rule change at the next pick: nothing is cached between picks', () => {
    const list = mixed30();
    assert.equal(runPrePick(list, { mini: true, planReason: 'scope changed' }).selected, 'N30');
    assert.equal(runPrePick(list, { mini: true }).selected, 'N02');
  });

  it('global smart pick: misfits are neither port-tested nor read, and cancellation reads nothing', async () => {
    const list = mixed30();
    const coord = () => new SmartNodeSelectionCoordinator(undefined, () => NOW, 0);
    const req = (g, extra = {}) => ({
      candidates: list.map((x) => x.meta), currentSelectedId: 'N30', pinnedCurrentNode: false,
      dedicatedBindingProfileIds: [], isPhysicalOnline: true, probeIfNoFreshRecord: true, gate: g, ...extra
    });
    const noProbe = async () => assert.fail('every record is fresh: nothing to probe');
    const m = gate(list);
    const mini = await coord().runSmartSelection(req(m.gate), noProbe);
    assert.equal(mini.recommendedProfileId, 'N02');
    assert.deepEqual(m.checked, ['N02']);
    const sing = await coord().runSmartSelection(req(undefined), noProbe);
    assert.equal(sing.recommendedProfileId, 'N01');
    const offline = gate(list);
    const off = await coord().runSmartSelection(req(offline.gate, { isPhysicalOnline: false }), noProbe);
    assert.equal(off.recommendedProfileId, 'N02', 'offline: the fresh record still picks, no dial');

    // Records that need a port check: the Trojan over gRPC one is never probed (no credential read for it).
    const mixedAges = mixed30((x) => {
      const n = Number(x.profile.profileId.slice(1));
      if (n === 1 || n === 3) Object.assign(x.meta, verified(x.meta.lastVerifiedLatencyMs, 2 * 3600_000));
    });
    const probed = [];
    const p = gate(mixedAges);
    const res = await coord().runSmartSelection(
      { ...req(p.gate), candidates: mixedAges.map((x) => x.meta) },
      async (pid) => { probed.push(pid); return { reachable: true, latencyMs: 25 }; }
    );
    assert.deepEqual(probed, ['N03']);
    assert.equal(res.recommendedProfileId, 'N02', 'fresh tunnel-verified 45 ms over a fresh port check');

    const c = coord();
    const pending = gate(mixedAges);
    const run = c.runSmartSelection({ ...req(pending.gate), candidates: mixedAges.map((x) => x.meta) },
      (_pid, _run, token) => new Promise((resolve) => token.onCancel(() => resolve({ reachable: false, latencyMs: -1 }))));
    await Promise.resolve();
    c.cancel('user_cancelled');
    const cancelled = await run;
    assert.equal(cancelled.blockedReasonCode, 'CANCELLED');
    assert.deepEqual(pending.checked, [], 'a cancelled pick reads no candidate');
  });

  it('group pick: the node a decision ends on is checked, with the same tiers and keep margins', () => {
    const sample = (ms) => [{ atMs: NOW - 1000, ok: true, latencyMs: ms }];
    const input = (id, ms) => ({ profileId: id, tcpStatus: 'tcp_reachable', tcpLatencyMs: ms, realSamples: sample(ms) });
    const refuse = (ids, planIds = []) => {
      const checked = [];
      return {
        checked,
        check: (id, verdict) => {
          checked.push(id);
          if (planIds.includes(id)) { verdict.planRefused = true; return 'plan'; }
          return ids.includes(id) ? 'node' : '';
        }
      };
    };
    const group = [input('A', 30), input('B', 50), input('C', 200)];
    let r = refuse(['A']);
    let d = FNP.decideRunnable(group, 'C', NOW, r.check, 8);
    assert.equal(d.decision.action, 'switch');
    assert.equal(d.decision.targetProfileId, 'B');
    assert.deepEqual(r.checked, ['A', 'B']);

    // The current node is best but cannot run: hand over, and say the current node is down.
    r = refuse(['C']);
    d = FNP.decideRunnable([input('A', 50), input('B', 60), input('C', 30)], 'C', NOW, r.check, 8);
    assert.equal(d.decision.targetProfileId, 'A');
    assert.equal(d.decision.reasonCode, 'PICK_SWITCH_CURRENT_DOWN');
    assert.deepEqual(r.checked, ['C', 'A']);

    // Keep margins still apply after a refusal: B 190 ms is not clearly better than C 200 ms.
    r = refuse(['A']);
    d = FNP.decideRunnable([input('A', 30), input('B', 190), input('C', 200)], 'C', NOW, r.check, 8);
    assert.equal(d.decision.action, 'keep');
    assert.deepEqual(r.checked, ['A', 'C']);

    r = refuse([], ['A']);
    d = FNP.decideRunnable(group, 'C', NOW, r.check, 8);
    assert.equal(d.planRefused, true);
    assert.equal(d.decision.action, 'none');
    assert.deepEqual(r.checked, ['A']);

    r = refuse(['A', 'B', 'C']);
    d = FNP.decideRunnable(group, 'C', NOW, r.check, 8);
    assert.equal(d.noneRunnable, true);
    assert.deepEqual(r.checked, ['A', 'B', 'C']);

    r = refuse(['A', 'B']);
    d = FNP.decideRunnable(group, 'C', NOW, r.check, 1);
    assert.equal(d.noneRunnable, true);
    assert.deepEqual(r.checked, ['A'], 'the cap holds for group picks too');
  });

  it('metadata never rules out a node mini-box can run (the real rebuild from saved fields)', () => {
    const metas = [];
    let n = 0;
    for (const protocol of ['trojan', 'vless', 'vmess', 'shadowsocks', 'hysteria2', 'tuic', 'anytls']) {
      for (const hasReality of [false, true]) {
        for (const flow of ['', 'xtls-rprx-vision', 'xtls-rprx-direct']) {
          for (const utlsFingerprint of ['', 'chrome', 'Chrome', 'bogus']) {
            for (const transportType of [undefined, 'tcp', 'ws', 'grpc']) {
              for (const alpn of [undefined, [], ['h2']]) {
                for (const tlsInsecure of [undefined, true]) {
                  for (const tlsEnabled of [true, false]) {
                    metas.push(mkMeta(`m${n++}`, { protocol, hasReality, flow, utlsFingerprint, transportType, alpn, tlsInsecure, tlsEnabled }));
                  }
                }
              }
            }
          }
        }
      }
    }
    // What Shadowsocks and VMess records carry beyond that: the cipher, the alterId and a plugin.
    for (const [protocol, ciphers] of [
      ['shadowsocks', ['', 'aes-128-gcm', 'aes-256-gcm', 'xchacha20-ietf-poly1305', '2022-blake3-aes-128-gcm', 'aes-256-cfb', 'none', 'AES-256-GCM']],
      ['vmess', ['', 'auto', 'aes-128-gcm', 'chacha20-poly1305', 'none', 'zero', 'aes-128-cfb', 'AUTO']]
    ]) {
      for (const cipherMethod of ciphers) {
        for (const alterId of [0, 1]) {
          for (const ssPluginName of [undefined, 'obfs-local']) {
            for (const tlsEnabled of [true, false]) {
              for (const transportType of [undefined, 'tcp', 'ws', 'grpc']) {
                metas.push(mkMeta(`m${n++}`, { protocol, cipherMethod, alterId, ssPluginName, tlsEnabled, transportType }));
              }
            }
          }
        }
      }
    }
    // And Hysteria2 and TUIC records: obfuscation, stated bandwidth, congestion control, UDP relay mode, 0-RTT.
    for (const alpn of [undefined, ['h3'], ['h2'], ['h3', 'h2'], ['h 3'], ['a', 'b', 'c', 'd', 'h3']]) {
      for (const hy2ObfsType of [undefined, '', 'salamander', 'gecko']) {
        for (const hy2UpMbps of [undefined, 0, 100, 1.5, 200000]) {
          metas.push(mkMeta(`m${n++}`, { protocol: 'hysteria2', alpn, hy2ObfsType, hy2UpMbps, hy2DownMbps: 300 }));
        }
      }
      for (const tuicCongestionControl of [undefined, '', 'bbr', 'cubic', 'new_reno', 'BBR', 'vegas']) {
        for (const tuicUdpRelayMode of [undefined, '', 'native', 'quic', 'udp']) {
          metas.push(mkMeta(`m${n++}`, { protocol: 'tuic', alpn, tuicCongestionControl, tuicUdpRelayMode, tuicZeroRtt: n % 2 === 0 }));
        }
      }
    }
    // And WebSocket records: the early data. Path and Host are in the vault.
    for (const protocol of ['trojan', 'vmess', 'vless']) {
      for (const wsMaxEarlyData of [undefined, 0, 2048, 1.5, 70000]) {
        for (const wsEarlyDataHeaderName of [undefined, '', 'X-Early', 'bad name']) {
          for (const utlsFingerprint of ['', 'chrome', 'bogus']) {
            metas.push(mkMeta(`m${n++}`, { protocol, transportType: 'ws', wsMaxEarlyData, wsEarlyDataHeaderName, utlsFingerprint }));
          }
        }
      }
    }
    const storeWith = (payload) => {
      const storage = new MemoryStorage();
      storage.writeTextAtomic('linkflow_profiles_v1.json', JSON.stringify({
        schemaVersion: 1, selectedProfileId: '', profiles: metas, subscriptions: [], updatedAtMs: 1
      }));
      return new ProfileStore(storage, {
        loadProfileSecret: () => ({ ok: true, found: true, payload, errorCode: '', errorMessage: '' })
      });
    };
    const good = storeWith({ s: '203.0.113.9', c: UUID, n: 'node.example.test', k: KEY, i: '0123456789abcdef', op: 'synthetic-obfs', tp: 'synthetic-tuic' });
    const named = storeWith({ s: 'node.example.test', c: UUID, n: 'node.example.test', k: KEY, i: '0123456789abcdef', op: 'synthetic-obfs', tp: 'synthetic-tuic' });
    const v6 = storeWith({ s: '2001:db8::9', c: UUID, n: 'node.example.test', k: KEY, i: '0123456789abcdef', op: 'synthetic-obfs', tp: 'synthetic-tuic' });
    const runnable = new Map();
    for (const raw of metas) {
      const meta = good.getProfileMeta(raw.profileId);
      const fits = PCM.miniBoxMetaCompatible(meta);
      // As the app reads it: an invalid record never resolves, on either core.
      const resolved = good.resolveProfileForConnect(raw.profileId);
      const full = resolved.ok && PCM.miniBoxNodeCompatible(resolved.profile);
      if (full) {
        assert.equal(fits, true, `${raw.profileId}: a node mini-box can run is never ruled out by its metadata`);
      }
      if (resolved.ok) {
        assert.equal(full, fits, `${raw.profileId}: for a valid record the metadata check is exact`);
      }
      if (full) runnable.set(raw.protocol, (runnable.get(raw.protocol) ?? 0) + 1);
      // A server given by name runs exactly like one given by address.
      const byName = named.resolveProfileForConnect(raw.profileId);
      assert.equal(byName.ok && PCM.miniBoxNodeCompatible(byName.profile), full, `${raw.profileId}: by name`);
      // An IPv6 server only shows in the vault: the on-demand check catches it.
      const byV6 = v6.resolveProfileForConnect(raw.profileId);
      assert.equal(byV6.ok && PCM.miniBoxNodeCompatible(byV6.profile), false);
    }
    assert.deepEqual([...runnable.keys()].sort(), ['anytls', 'hysteria2', 'shadowsocks', 'trojan', 'tuic', 'vless', 'vmess'], 'these protocols do run');
  });

  it('every selection path in the app goes through the gate, against what will run', () => {
    const index = readEts('pages/Index.ets');
    assert.equal(index.includes('this.miniPickError(prePick.recommendedProfileId)'), false, 'no single first-place check');
    assert.equal(index.includes('this.miniPickError(decision.recommendedProfileId)'), false);
    const toggle = blockAfter(index, 'private async handleToggleConnection(');
    assert.match(toggle, /SmartNodeSelector\.selectBestRunnableNode\(/);
    const global = blockAfter(index, 'private async handleSmartPickFastestNode(');
    assert.match(global, /this\.miniRunnableGate\(runningForPick \? this\.lastFailoverBlueprint : null\)/);
    assert.match(global, /gate: pickGate !== null \? pickGate : undefined/);
    assert.match(global, /'PLAN_REFUSED'/);
    assert.match(global, /'NONE_RUNNABLE'/);
    const groupPick = blockAfter(index, 'private async handleStartSmartPick(');
    assert.match(groupPick, /groupGate\.metaFits\(m\)/, 'misfits are not port-tested');
    assert.match(groupPick, /FastestNodePicker\.decideRunnable\(/);
    assert.match(groupPick, /this\.miniPickError\(id, verdict, running\)/, 'connected: the running blueprint');
    const failover = blockAfter(index, 'private isFailoverCandidateAvailable(');
    assert.match(failover, /ProfileConfigManager\.miniBoxMetaCompatible\(meta\)/);
    const candidate = blockAfter(index, 'private miniCandidateError(');
    assert.match(candidate, /ProfileConfigManager\.miniBoxRefusesOnlyTheNode\(plan\) \? refusal : forEveryNode\(refusal\)/);
    assert.ok(candidate.split('forEveryNode(').length - 1 >= 5, 'routing settings, build, other exits, plan, rule files');
    const pickCheck = blockAfter(index, 'private miniPickError(');
    assert.match(pickCheck, /preserved !== null \? preserved\.splitResolution/);
    // Switching while connected: the coordinator's validation keeps the preserved blueprint.
    assert.match(blockAfter(index, 'private async switchProfileWithRollback('), /this\.miniCandidateError\(r, bp !== null/);

    const ctrl = readEts('core/ConnectionController.ets');
    const choice = blockAfter(ctrl, 'public setMiniBoxChoice(');
    assert.match(choice, /if \(changed && !this\.holdsSessionRuleFiles\(\)\)/);
    assert.match(choice, /this\.sessionRuleSource = null;/, 'a repair after a core change runs on the chosen core');
  });
});
