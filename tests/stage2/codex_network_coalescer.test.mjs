import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { test } from 'node:test';

const source = new URL('../../app/entry/src/main/ets/core/NetworkEventCoalescer.ets', import.meta.url);
const js = stripTypeScriptTypes(readFileSync(source, 'utf8'), { mode: 'transform' });
const { NetworkEventCoalescer } = await import('data:text/javascript,' + encodeURIComponent(js));

function wifi(c, id) {
  return c.evaluate('netAvailable', id, ['WIFI'], 'd1', 'wlan0', 'r1', true);
}

function assertQuiet(event, epoch, available = true) {
  assert.equal(event.changeKind, 'NONE');
  assert.equal(event.shouldNotifyCore, false);
  assert.equal(event.physicalIdentityChanged, undefined);
  assert.equal(event.networkEpoch, epoch);
  assert.equal(event.effectiveAvailable, available);
}

test('new network does not borrow a previous interface while its properties are pending', () => {
  const c = new NetworkEventCoalescer();
  wifi(c, 101);
  const switched = c.evaluate('netAvailable', 102, ['CELLULAR']);
  assert.equal(switched.changeKind, 'HARD_SWITCH');
  assert.equal(switched.physicalIdentityChanged, undefined);
  assert.equal(switched.coreNetPayload, 'CELLULAR||#');
  const filled = c.evaluate('netConnectionPropertiesChange', 102, ['CELLULAR'], 'd2', 'rmnet0', 'r2');
  assertQuiet(filled, switched.networkEpoch);
  assert.equal(c.getStats().activeInterface, 'rmnet0');
  assert.equal(c.getStats().hardInterfaceResetCount, 2);
  assertQuiet(c.evaluate('netCapabilitiesChange', 102, []), switched.networkEpoch);
  assert.equal(c.getStats().activeInterface, 'rmnet0');
  assert.equal(c.getStats().activeBearer, 'CELLULAR');
});

test('missing bearer and interface can be enriched independently, even after offline', () => {
  const c = new NetworkEventCoalescer();
  wifi(c, 101);
  const switched = c.evaluate('netAvailable', 102, []);
  assert.equal(switched.coreNetPayload, 'UNKNOWN||#');
  assertQuiet(c.evaluate('netCapabilitiesChange', 102, ['CELLULAR']), switched.networkEpoch);
  assertQuiet(c.evaluate('netConnectionPropertiesChange', 102, [], 'd2', 'rmnet0', 'r2'), switched.networkEpoch);
  assert.equal(c.getStats().activeBearer, 'CELLULAR');
  assert.equal(c.getStats().activeInterface, 'rmnet0');
  c.evaluate('netUnavailable', 0, []);
  const restored = c.evaluate('netAvailable', 102, []);
  assert.equal(restored.changeKind, 'RESTORED');
  assert.equal(restored.coreNetPayload, 'UNKNOWN||#');
  assertQuiet(c.evaluate('netCapabilitiesChange', 102, ['WIFI'], 'd1', 'wlan0', 'r1'), restored.networkEpoch);
  assert.equal(c.getStats().activeBearer, 'WIFI');
});

test('non-default callbacks cannot select an initial network or prematurely resume offline recovery', () => {
  const c = new NetworkEventCoalescer();
  const firstEpoch = c.getNetworkEpoch();
  assertQuiet(c.evaluate('netAvailable', 103, ['CELLULAR'], '', 'rmnet1', '', false), firstEpoch);
  assert.equal(c.getStats().activePhysicalNetId, 0);
  const first = wifi(c, 101);
  assertQuiet(c.evaluate('netCapabilitiesChange', 101, ['WIFI'], 'stale', 'wlan1', '', false), first.networkEpoch);
  assert.equal(c.evaluate('netLost', 101, []).changeKind, 'OFFLINE');
  const epoch = c.getNetworkEpoch();
  for (const name of ['netConnectionPropertiesChange', 'netCapabilitiesChange', 'netAvailable']) {
    assertQuiet(c.evaluate(name, 101, ['WIFI'], 'd1', 'wlan0', 'r1', false), epoch, false);
  }
  assert.equal(c.getStats().activePhysicalNetId, 0);
  const restored = c.evaluate('netCapabilitiesChange', 102, ['CELLULAR'], 'd2', 'rmnet0', 'r2', true);
  assert.equal(restored.changeKind, 'RESTORED');
  assert.equal(restored.physicalIdentityChanged, undefined);
  assert.equal(restored.networkEpoch, epoch + 1);
  assertQuiet(c.evaluate('netLost', 101, []), restored.networkEpoch);
});

test('true DNS, route, interface and bearer changes still take effect after enrichment', () => {
  const c = new NetworkEventCoalescer();
  const first = c.evaluate('netAvailable', 101, ['WIFI']);
  assertQuiet(c.evaluate('netConnectionPropertiesChange', 101, ['WIFI'], 'd1', 'wlan0', 'r1'), first.networkEpoch);
  const dns = c.evaluate('netConnectionPropertiesChange', 101, [], 'd2');
  assert.equal(dns.changeKind, 'SOFT_DNS_ROUTE');
  assert.equal(dns.physicalIdentityChanged, undefined);
  assert.equal(dns.coreNetPayload, 'WIFI|wlan0|r1#d2');
  const route = c.evaluate('netConnectionPropertiesChange', 101, [], '', '', 'r2');
  assert.equal(route.changeKind, 'SOFT_DNS_ROUTE');
  assert.equal(route.coreNetPayload, 'WIFI|wlan0|r2#d2');
  const iface = c.evaluate('netConnectionPropertiesChange', 101, [], '', 'wlan1');
  assert.equal(iface.changeKind, 'HARD_SWITCH');
  assert.equal(iface.physicalIdentityChanged, true);
  assert.equal(iface.coreNetPayload, 'WIFI|wlan1|#');
  const bearer = c.evaluate('netCapabilitiesChange', 101, ['CELLULAR']);
  assert.equal(bearer.changeKind, 'HARD_SWITCH');
  assert.equal(bearer.physicalIdentityChanged, true);
  assert.equal(bearer.coreNetPayload, 'CELLULAR||#');
  assert.equal(c.getStats().softDnsRouteResetCount, 2);
  assert.equal(c.getStats().hardInterfaceResetCount, 3);
});

test('the first same-netId notification after late metadata flags only a real physical change', () => {
  const c = new NetworkEventCoalescer();
  const joined = c.evaluate('netAvailable', 101, []);
  assertQuiet(c.evaluate('netCapabilitiesChange', 101, ['WIFI'], 'd1', 'wlan0', 'r1'), joined.networkEpoch);
  const changed = c.evaluate('netCapabilitiesChange', 101, ['WIFI'], 'd1', 'wlan1', 'r1');
  assert.equal(changed.physicalIdentityChanged, true);
  assert.equal(changed.changeKind, 'HARD_SWITCH');
  assert.equal(changed.networkEpoch, joined.networkEpoch + 1);
  assert.equal(changed.coreNetPayload, 'WIFI|wlan1|r1#d1');
  assertQuiet(c.evaluate('netAvailable', 101, ['WIFI'], 'd1', 'wlan1', 'r1'), changed.networkEpoch);
});

test('100 cycles of late properties, stale echoes and duplicate restores produce no extra resets', () => {
  const c = new NetworkEventCoalescer();
  wifi(c, 1);
  for (let i = 0; i < 100; i++) {
    const id = 2 + 2 * i;
    const next = c.evaluate('netAvailable', id, ['CELLULAR']);
    assert.equal(next.changeKind, 'HARD_SWITCH');
    assertQuiet(c.evaluate('netConnectionPropertiesChange', id, ['CELLULAR'], 'd2', 'rmnet0', 'r2'), next.networkEpoch);
    assertQuiet(c.evaluate('netLost', id - 1, []), next.networkEpoch);
    const lost = c.evaluate('netLost', id, []);
    assert.equal(lost.changeKind, 'OFFLINE');
    assertQuiet(c.evaluate('netUnavailable', 0, []), lost.networkEpoch, false);
    assertQuiet(c.evaluate('netConnectionPropertiesChange', id, ['CELLULAR'], 'd2', 'rmnet0', 'r2', false), lost.networkEpoch, false);
    assertQuiet(c.evaluate('netAvailable', 999, ['VPN']), lost.networkEpoch, false);
    const back = wifi(c, id + 1);
    assert.equal(back.changeKind, 'RESTORED');
    assertQuiet(wifi(c, id + 1), back.networkEpoch);
    assertQuiet(wifi(c, id + 1), back.networkEpoch);
  }
  const stats = c.getStats();
  assert.equal(stats.rawCallbackCount, 1001);
  assert.equal(stats.networkEpoch, 302);
  assert.equal(stats.hardInterfaceResetCount, 301);
  assert.equal(stats.softDnsRouteResetCount, 0);
  assert.equal(stats.ignoredStaleLostCount, 100);
  assert.equal(stats.ignoredSecondaryNetCount, 100);
  assert.equal(stats.ignoredVpnCount, 100);
});
