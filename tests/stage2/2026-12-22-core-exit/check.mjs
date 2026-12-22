// Loads the real NAPI bridge and the real Go core (host builds, made by run.sh) and lets a synthetic TUN
// reach EOF while nothing polls. Expected: one event with that session's number, and none for a user stop.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { setTimeout as sleep } from 'node:timers/promises';
const load = createRequire(import.meta.url);
const [bridgePath, hostPath] = process.argv.slice(2);
const bridge = load(bridgePath);
const host = load(hostPath);
const config = JSON.stringify({
  dns: { servers: [{ tag: 'bootstrap', type: 'udp', server: '192.0.2.53' }] },
  inbounds: [{ type: 'tun', tag: 'tun-in', address: ['10.88.0.2/24'], mtu: 1400, auto_route: false, stack: 'gvisor' }],
  outbounds: [{ type: 'direct', tag: 'direct' }],
  route: { auto_detect_interface: false, default_domain_resolver: 'bootstrap', rules: [{ protocol: 'dns', action: 'hijack-dns' }] }
});
const probe = JSON.parse(bridge.probeCoreLibrary());
assert.equal(probe.loaded, true, probe.errorMessage);
const seen = [];
assert.equal(bridge.setCoreExitListener((id) => seen.push(id)), true);
const start = () => {
  const r = JSON.parse(bridge.startCore(host.openTun(), config, process.argv[4], process.argv[4], 40));
  assert.equal(r.ok, true, r.errorMessage);
  return r.sessionId;
};
const until = async (ok) => { for (let i = 0; i < 200 && !ok(); i++) await sleep(10); };

const first = start();
await sleep(50);
assert.deepEqual(seen, [], 'a healthy session announces nothing');
host.revokeTun();
await until(() => seen.length > 0);
assert.deepEqual(seen, [first], 'the exit reaches ArkTS without one status or metrics call');
const m = JSON.parse(bridge.getCoreMetrics());
assert.equal(m.running, false);
assert.equal(m.lastErrorCode, 'ERR_TUN_IO_EXITED');
console.log(`exit announced once, session=${first} cause=${m.lastExitCause}`);

const second = start();
assert.notEqual(second, first);
assert.equal(JSON.parse(bridge.stopCore()).ok, true);
host.revokeTun();
await sleep(100);
assert.deepEqual(seen, [first], 'a deliberate stop is not a fault');

const third = start();
const later = [];
assert.equal(bridge.setCoreExitListener((id) => later.push(id)), true, 'replacing the listener');
assert.equal(bridge.setCoreExitListener(null), false, 'clearing the listener');
host.revokeTun();
await sleep(150);
assert.deepEqual([seen, later], [[first], []], 'a cleared listener is never called');
assert.equal(JSON.parse(bridge.getCoreMetrics()).running, false, `session ${third} did end`);
console.log('user stop and cleared listener stay silent');
