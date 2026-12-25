// Loads the real NAPI bridge and the real Go core (host builds, made by run.sh). A VPN process that has just begun first says
// which node to go on with, and starts the core after that. Nothing else has loaded the core's library by then.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
const load = createRequire(import.meta.url);
const [bridgePath, hostPath, work, core] = process.argv.slice(2);
const bridge = load(bridgePath);
const host = load(hostPath);
const node = (tag, port) => ({ type: 'shadowsocks', tag, server: '203.0.113.7', server_port: port, method: 'aes-128-gcm', password: 'synthetic' });
const tun = { type: 'tun', address: ['10.88.0.2/24'], mtu: 1400 };
const mini = (tag, port) => ({ tag, protocol: 'shadowsocks', server: '203.0.113.7', server_port: port, method: 'aes-128-gcm', password: 'synthetic' });
const document = JSON.stringify(core === 'mini-box'
  ? { linkflow_core: 'mini-box', policy: 'global_proxy', ...mini('a', 1), dns_ip: '1.1.1.1', local_dns_ip: '223.5.5.5', bypass_private: true,
    inbounds: [tun], backups: [mini('b', 2)] }
  : { dns: { servers: [{ tag: 'bootstrap', type: 'udp', server: '192.0.2.53' }, { tag: 'remote', type: 'tls', server: '1.1.1.1', detour: 'proxy' }] },
    inbounds: [{ ...tun, tag: 'tun-in', auto_route: false, stack: 'gvisor' }],
    outbounds: [{ type: 'failover', tag: 'proxy', outbounds: ['a', 'b'] }, node('a', 1), node('b', 2)],
    route: { auto_detect_interface: false, default_domain_resolver: 'bootstrap', rules: [{ protocol: 'dns', action: 'hijack-dns' }] } });

const nets = () => JSON.parse(bridge.probePhysicalNet());
const tell = (text, netId = 0, available = false) => {
  const r = JSON.parse(bridge.notifyNetworkChange(text, netId, available));
  assert.equal(r.ok, true, `${text}: ${r.errorCode} ${r.errorMessage}`);
};
const start = () => {
  const r = JSON.parse(bridge.startCore(host.openTun(), document, work, work, 40));
  assert.equal(r.ok, true, r.errorMessage);
};
const stop = () => {
  assert.equal(JSON.parse(bridge.stopCore()).ok, true);
  host.revokeTun();
};
const uses = (tag, backups) => {
  const { nodeFailover: f } = JSON.parse(bridge.getCoreMetrics());
  assert.deepEqual([f?.nodes, f?.node, f?.backups, f?.changes], [['a', 'b'], tag, backups, 0]);
};

tell('NODES|=b'); // the very first call
assert.deepEqual(nets(), { updates: 0, resets: 0 }, 'it says nothing about the network');
start();
uses('b', 1);
tell('NODES|');
uses('b', 0);
tell('NODES|a,b');
uses('b', 1);
assert.deepEqual(nets(), { updates: 0, resets: 0 });
tell('WIFI|wlan0', 7, true);
assert.deepEqual(nets(), { updates: 1, resets: 0 }, 'a change of network does');
uses('b', 1);
stop();
tell('NODES|*'); // the user connects
start();
uses('a', 1);
stop();
console.log(`${core}: orders before the first start reach the core, and leave the network alone`);
process.exit(0);
