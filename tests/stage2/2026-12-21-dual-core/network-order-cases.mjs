
// Regression cases for the gap between registering and receiving a usable callback.
for (const [label, event, payload] of [
  ['our own VPN', 'netAvailable', { netId: 900 }],
  ['a secondary network', 'netAvailable', { netId: 200 }],
  ['empty capabilities', 'netCapabilitiesChange', { netHandle: { netId: 300 }, netCap: { bearerTypes: [] } }]
]) {
  test(`extension: ${label} must not suppress the initial physical default check`, () => {
    const { net, ext, kinds } = extensionHarness();
    ext.registerNetworkObserver();
    const c = net.conns[0];
    // Simulate a lost first Wi-Fi notification. 100 is still the physical default.
    c.fire(event, payload);
    assert.deepEqual(kinds(), [], 'noise alone cannot switch the tunnel');
    net.defaultReads = 0;
    c.registered(undefined);
    assert.deepEqual(kinds(), ['netAvailable:100:HARD_SWITCH']);
    assert.equal(ext.netCoalescer.getStats().activePhysicalNetId, 100);
    assert(net.defaultReads <= 2, 'a single bounded reconciliation');
    c.fire('netAvailable', { netId: 100 });
    assert.deepEqual(kinds(), ['netAvailable:100:HARD_SWITCH'], 'no second reset on a late Wi-Fi callback');
  });
}

test('extension: on re-arm, a VPN callback cannot leave recovered Wi-Fi stuck offline', () => {
  const { net, ext, kinds } = extensionHarness();
  net.defaultId = 0;
  ext.registerNetworkObserver();
  const old = net.conns[0];
  old.fire('netUnavailable');
  old.registered({ code: 2100003 });
  assert.equal(ext.netCoalescer.getStats().networkAvailable, false);
  net.defaultId = 100;
  ext.rearmNetworkObserverIfFailed('sys_event:ON');
  const c = net.conns[1];
  c.fire('netAvailable', { netId: 900 });
  c.registered(undefined);
  assert.equal(ext.netCoalescer.getStats().networkAvailable, true);
  assert.deepEqual(kinds(), ['netUnavailable:0:OFFLINE', 'netAvailable:100:RESTORED']);
  old.fire('netLost', { netId: 100 });
  assert.equal(ext.netCoalescer.getStats().activePhysicalNetId, 100, 'detached observer cannot undo recovery');
});

test('UI: a confirmed loss during registration invalidates the pending startup result', async () => {
  const { net, svc, hooks } = uiHarness();
  svc.startNetworkMonitor();
  const c = net.conns[0];
  // The initial capability lookup for 100 resolves on the next microtask.
  net.defaultId = 0;
  c.registered(undefined);
  await flush();
  assert.equal(hooks.length, 1, 'emit a single offline edge');
  assert.match(hooks[0], /^(initial_default_net|netUnavailable):0$/);
  net.defaultId = 300;
  c.fire('netAvailable', { netId: 300 });
  assert.deepEqual(hooks.slice(1), ['netAvailable:300']);
});

test('UI: a no-network startup stays offline until a physical bearer really returns', async () => {
  const { net, svc, hooks } = uiHarness();
  net.defaultId = 0;
  svc.startNetworkMonitor();
  const c = net.conns[0];
  c.fire('netAvailable', { netId: 900 });
  c.registered(undefined);
  await flush();
  assert.deepEqual(hooks, ['initial_default_net:0']);
  net.defaultId = 100;
  c.fire('netAvailable', { netId: 100 });
  assert.deepEqual(hooks, ['initial_default_net:0', 'netAvailable:100']);
});

test('extension and UI: delayed registration and capabilities cannot revive stopped observers', async () => {
  const { net, ext, kinds } = extensionHarness();
  ext.registerNetworkObserver();
  const old = net.conns[0];
  old.fire('netAvailable', { netId: 900 });
  ext.unregisterNetworkObserver();
  old.registered(undefined);
  old.fire('netAvailable', { netId: 100 });
  ext.rearmNetworkObserverIfFailed('sys_event:ON');
  assert.deepEqual(kinds(), []);
  assert.equal(net.conns.length, 1);
  assert.equal(ext.netConn, null);
  const ui = uiHarness();
  ui.svc.startNetworkMonitor();
  ui.svc.stopNetworkMonitor();
  ui.net.defaultId = 0;
  ui.net.conns[0].registered(undefined);
  ui.svc.rearmExtensionStateSubscription(() => {});
  await flush();
  assert.deepEqual(ui.hooks, []);
  assert.equal(ui.net.conns.length, 1);
  assert.equal(ui.svc.netConn, null);
});
