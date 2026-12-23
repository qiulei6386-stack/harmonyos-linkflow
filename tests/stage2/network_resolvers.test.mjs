// The VPN extension tells the core the resolvers of the physical network itself (core/mini-box/directdns): with a core that
// starts, before a change of the network, and when a network learns them late. Never into a log, an event or a snapshot.
// The real extension and coalescer; the system and the core are in-memory fakes.
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';
import { createContext, runInContext } from 'node:vm';

const source = path => readFileSync(new URL(`../../app/entry/src/main/ets/${path}.ets`, import.meta.url), 'utf8');

function load(scope, path, names) {
  const code = stripTypeScriptTypes(source(path), { mode: 'strip' })
    .replace(/^import\s+[^;]+;/gm, '').replace(/^export\s+(?:default\s+)?/gm, '');
  Object.assign(scope, runInContext(`(() => { "use strict";\n${code}\nreturn {${names}}; })()`, scope));
}

function setup({ coreRunning = true, answers = true } = {}) {
  const nets = new Map(), told = [], records = [], listeners = {};
  const noop = () => {};
  let reads = 0;
  const net = (netId, name, dnses, bearers = ['WIFI']) => {
    nets.set(netId, { interfaceName: name, dnses: dnses.map(address => ({ address })), routes: [], bearers });
    return { netId };
  };
  const scope = createContext({
    VpnExtensionAbility: class {}, SplitTunnelMode: { ALL_APPS: 'ALL_APPS' }, PrivacyConsent: { FILE_NAME: 'consent', isCurrent: () => true },
    connection: {
      createNetConnection: () => ({ on: (name, fn) => { listeners[name] = fn; }, register: fn => { listeners.registered = fn; }, unregister: noop }),
      getDefaultNetSync: () => ({ netId: 100 }), // the VPN
      getAllNetsSync: () => { reads++; return [...nets.keys(), 100].map(netId => ({ netId })); },
      getConnectionPropertiesSync: ({ netId }) => {
        if (!nets.has(netId)) throw Error('no such network');
        return nets.get(netId);
      },
      getNetCapabilitiesSync: ({ netId }) => ({ bearerTypes: netId === 100 ? ['VPN'] : nets.get(netId).bearers })
    },
    NativeCoreAdapter: {
      notifyNetworkChange: (...args) => { told.push(args); return { ok: answers, errorCode: '', errorMessage: '' }; },
      stopCore: noop,
      startCore: () => ({ ok: true, running: true, sessionId: 7, errorCode: '', errorMessage: '' })
    }
  });
  load(scope, 'core/NetworkEventCoalescer', ['NetworkEventCoalescer', 'NetworkLossHistory']);
  load(scope, 'vpn/LinkFlowVpnExtensionAbility', ['LinkFlowVpnExtensionAbility']);
  const ext = Object.assign(new scope.LinkFlowVpnExtensionAbility(), {
    activeGeneration: 1, coreRunning,
    recoveryExecutor: { setNetworkAvailable: noop, onNetworkEpochChanged: noop, reportFault: noop },
    recordEvent: (...args) => records.push(JSON.stringify(args)),
    captureAndPersistCoreMetrics: (...args) => { records.push(JSON.stringify(args)); return true; },
    reevaluateExtensionPowerPolicy: () => true,
    mapBearers: types => types
  });
  ext.registerNetworkObserver();
  const change = netId => listeners.netConnectionPropertiesChange({ netHandle: { netId }, connectionProperties: nets.get(netId) });
  return { ext, told, records, listeners, net, nets, change, reads: () => reads };
}

const lists = told => told.map(([what]) => what).filter(what => what.startsWith('RESOLVERS|'));

test('a new network\'s resolvers reach the core before the change itself', () => {
  const s = setup();
  s.listeners.netAvailable(s.net(8, 'wlan0', ['192.168.1.1', '240e::1', '192.168.1.1', ' ', 'bad|x,y']));
  assert.equal(s.told.length, 2);
  assert.deepEqual(s.told[0], ['RESOLVERS|192.168.1.1,240e::1', 8, true]);
  assert.match(s.told[1][0], /^WIFI\|wlan0\|/);
  s.listeners.netAvailable(s.net(9, 'rmnet0', ['10.20.0.1'], ['CELLULAR']));
  assert.deepEqual(s.told[2], ['RESOLVERS|10.20.0.1', 9, true]);
  assert.match(s.told[3][0], /^CELLULAR\|rmnet0\|/);
  assert.equal(s.told.length, 4);
});

test('another network with the same resolver address is told: the core forgets what it learned of the old one', () => {
  const s = setup();
  s.listeners.netAvailable(s.net(8, 'wlan0', ['192.168.1.1']));
  s.listeners.netAvailable(s.net(9, 'wlan0', ['192.168.1.1']));
  assert.deepEqual(s.told.filter(([what]) => what.startsWith('RES')).map(([what, id]) => [what, id]), [['RESOLVERS|192.168.1.1', 8], ['RESOLVERS|192.168.1.1', 9]]);
});

test('resolvers a network learns late are told once, and are no change of the network', () => {
  const s = setup();
  s.listeners.netAvailable(s.net(8, 'wlan0', []));
  assert.deepEqual(lists(s.told), []);
  const before = s.told.length;
  const reads = s.reads();
  s.net(8, 'wlan0', ['192.168.1.1']);
  for (let i = 0; i < 300; i++) s.change(8);
  assert.deepEqual(s.told.slice(before), [['RESOLVERS|192.168.1.1', 8, true]]);
  assert.equal(s.reads(), reads); // the event brings them along
});

test('a secondary network\'s resolvers are not taken', () => {
  const s = setup();
  s.listeners.netAvailable(s.net(8, 'wlan0', ['192.168.1.1']));
  const before = s.told.length;
  s.net(9, 'rmnet0', ['10.20.0.1'], ['CELLULAR']);
  s.change(9);
  assert.equal(s.told.length, before);
});

test('unreadable properties make the core forget the network before', () => {
  const s = setup();
  s.listeners.netAvailable(s.net(8, 'wlan0', ['192.168.1.1']));
  const next = s.net(9, 'rmnet0', ['10.20.0.1'], ['CELLULAR']);
  const read = s.nets.get(9);
  Object.defineProperty(read, 'dnses', { get() { throw Error('gone'); } });
  s.listeners.netAvailable(next);
  assert.deepEqual(lists(s.told), ['RESOLVERS|192.168.1.1', 'RESOLVERS|']);
});

test('nothing is told without a core, without a network or after the end', () => {
  const s = setup({ coreRunning: false });
  s.listeners.netAvailable(s.net(8, 'wlan0', ['192.168.1.1']));
  assert.deepEqual(lists(s.told), []);
  s.ext.coreRunning = true;
  s.ext.shareNetworkResolvers(true);
  assert.deepEqual(lists(s.told), ['RESOLVERS|192.168.1.1']);
  s.ext.destroying = true;
  s.ext.shareNetworkResolvers(true);
  const none = setup();
  none.ext.shareNetworkResolvers(true);
  assert.equal(lists(s.told).length + none.told.length, 1);
});

test('a refused message is tried again with the next occasion', () => {
  const s = setup({ answers: false });
  s.listeners.netAvailable(s.net(8, 'wlan0', ['192.168.1.1']));
  s.change(8);
  assert.deepEqual(lists(s.told), ['RESOLVERS|192.168.1.1', 'RESOLVERS|192.168.1.1']);
});

test('a core that was started again is told at once', () => {
  const s = setup();
  s.listeners.netAvailable(s.net(8, 'wlan0', ['192.168.1.1']));
  const before = s.told.length;
  const body = source('vpn/LinkFlowVpnExtensionAbility');
  assert.equal(body.match(/this\.coreRunning = (?:true|startRes\.ok && startRes\.running);\n\s+this\.shareNetworkResolvers\(true\);/g)?.length, 2, 'both starts of the core tell it');
  s.ext.shareNetworkResolvers(true);
  assert.deepEqual(s.told.slice(before), [['RESOLVERS|192.168.1.1', 8, true]]);
});

test('no address is written down anywhere', () => {
  const s = setup();
  s.listeners.netAvailable(s.net(8, 'wlan0', ['192.168.77.1', '240e:77::1']));
  s.net(8, 'wlan0', ['192.168.77.2']);
  s.change(8);
  s.listeners.netLost({ netId: 8 });
  assert.ok(s.records.length > 0);
  assert.equal(s.records.some(line => line.includes('192.168.77') || line.includes('240e:77')), false);
  assert.equal(s.told.filter(([what]) => !what.startsWith('RESOLVERS|')).some(([what]) => what.includes('192.168.77') || what.includes('240e:77')), false);
});
