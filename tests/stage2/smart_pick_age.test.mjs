// Synthetic latency evidence only. No file writes, sockets or saved profiles.
// Run from the source root with Node 24 and node --test tests/stage2/smart_pick_age.test.mjs.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';

const core = (name) => readFileSync('app/entry/src/main/ets/core/' + name + '.ets', 'utf8');

// Compile the real latency classifier and both selection classes in memory.
// Keep the actual batch scheduler so the probe result also takes the production merge path.
function loadSelector() {
  const store = core('ProfileStore');
  const protocols = store.match(/^export const TCP_PORT_CHECK_NOT_APPLICABLE_PROTOCOLS.*$/m);
  const first = store.indexOf('  public static isTcpPortCheckMeaningful(');
  const last = store.indexOf('  public listProfiles(', first);
  assert.ok(protocols && first >= 0 && last > first, 'real latency methods must be available');
  const source = [
    protocols[0],
    'class ProfileStore {',
    store.slice(first, last),
    '}',
    core('BatchLatencyTestCoordinator'),
    core('SmartNodeSelector')
  ].join('\n').replace(/^import .*$/gm, '').replace(/^export /gm, '');
  const code = stripTypeScriptTypes(source, { mode: 'transform' });
  return new Function(code + '\nreturn { SmartNodeSelector, SmartNodeSelectionCoordinator, ' +
    'SMART_FRESH_VERIFIED_TTL_MS, SMART_FRESH_TCP_TTL_MS };')();
}

const {
  SmartNodeSelector, SmartNodeSelectionCoordinator,
  SMART_FRESH_VERIFIED_TTL_MS: tunnelTtl, SMART_FRESH_TCP_TTL_MS: tcpTtl
} = loadSelector();
const now = 1_770_000_000_000;
const node = (profileId, protocol, evidence = {}) => ({
  profileId, name: profileId, protocol, ...evidence
});
const verified = (time, ms = 7) => ({
  lastVerifiedLatencyMs: ms,
  lastVerifiedCheckedAtMs: time,
  lastLatencyCheckedAtMs: time,
  lastLatencySource: 'tunnel_verified',
  lastLatencyReachable: true
});
const tcp = (time, ms = 402) => ({
  lastTcpCheckedAtMs: time, lastTcpLatencyMs: ms, lastTcpReachable: true
});
const rank = (...nodes) => SmartNodeSelector.selectBestNode(nodes, 'A', false, [], now);
const expectTcp = (result, ms) => {
  assert.equal(result.ok, true);
  assert.equal(result.recommendedProfileId, 'B');
  assert.equal(result.recommendedTier, 'fresh_tcp_only');
  assert.equal(result.endToEndVerified, false);
  assert.equal(result.recommendedLatencyMs, ms);
};

async function pick(candidate, online = true) {
  const probes = [];
  const coordinator = new SmartNodeSelectionCoordinator(undefined, () => now);
  const result = await coordinator.runSmartSelection({
    candidates: [node('A', 'tuic'), candidate],
    currentSelectedId: 'A',
    pinnedCurrentNode: false,
    dedicatedBindingProfileIds: [],
    isPhysicalOnline: online,
    preferVerifiedOnPick: true,
    probeIfNoFreshRecord: true
  }, async id => {
    probes.push(id);
    return { reachable: true, latencyMs: 502 };
  });
  return { probes, result };
}

for (const [label, time] of [
  ['expired', now - tunnelTtl - 1], ['future', now + 1], ['undated', 0]
]) {
  test(label + ' tunnel evidence cannot select a UDP node on its own', async () => {
    const { probes, result } = await pick(node('B', 'hysteria2', verified(time)));
    assert.deepEqual(probes, []);
    assert.equal(result.ok, false);
    assert.equal(result.recommendedProfileId, '');
    assert.equal(result.endToEndVerified, false);
  });

  test(label + ' tunnel evidence cannot borrow the timestamp of a fresh TCP check', () => {
    const candidate = node('B', 'trojan', { ...verified(time), ...tcp(now - 100) });
    expectTcp(rank(candidate), 402);
  });
}

for (const [label, time] of [['expired', now - tcpTtl - 1], ['future', now + 1]]) {
  test(label + ' TCP evidence cannot select a node without a new probe', () => {
    const result = rank(node('B', 'trojan', tcp(time)));
    assert.equal(result.ok, false);
    assert.equal(result.recommendedProfileId, '');
    assert.equal(result.endToEndVerified, false);
  });
}

test('a real scheduler run uses the new TCP latency after a two-hour-old tunnel success', async () => {
  const { probes, result } = await pick(node('B', 'trojan', verified(now - 7_200_000)));
  assert.deepEqual(probes, ['B']);
  expectTcp(result, 502);
});

test('latency ranking uses the current TCP sample rather than the old tunnel number', () => {
  const b = node('B', 'trojan', { ...verified(now - 7_200_000), ...tcp(now - 100, 40) });
  const c = node('C', 'trojan', tcp(now - 100, 200));
  expectTcp(rank(c, b), 40);
});

test('the last millisecond of the verified window is valid and needs no probe', async () => {
  const { probes, result } = await pick(node('B', 'trojan', verified(now - tunnelTtl)));
  assert.deepEqual(probes, []);
  assert.equal(result.recommendedTier, 'fresh_verified');
  assert.equal(result.recommendedLatencyMs, 7);
  assert.equal(result.endToEndVerified, true);
});

test('the last millisecond of the TCP window is valid for port reachability only', () => {
  expectTcp(rank(node('B', 'trojan', tcp(now - tcpTtl))), 402);
});

test('a newer failed port check still disqualifies an older successful tunnel', () => {
  const result = rank(node('B', 'trojan', {
    ...verified(now - 2_000),
    lastTcpCheckedAtMs: now - 500, lastTcpLatencyMs: -1, lastTcpReachable: false
  }));
  assert.equal(result.ok, false);
  assert.equal(result.endToEndVerified, false);
});

test('offline selection makes no TCP probes after tunnel evidence expires', async () => {
  const { probes, result } = await pick(node('B', 'trojan', verified(now - 7_200_000)), false);
  assert.deepEqual(probes, []);
  assert.equal(result.ok, false);
  assert.equal(result.blockedReasonCode, 'OFFLINE');
});
