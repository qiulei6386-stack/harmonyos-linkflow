// 第四轮补充检查。Node 24，在仓库根目录运行以下命令。
// node tests/stage2/2026-12-18-round4/round4-repro/power-snapshot-repro.mjs
// 传入 --check-baseline 可检查被测版本 4904a19 的观测值。后续改进可能改变这些观测值。
// 只读取三个本地源文件，在内存中模拟事件和计时，结果写到标准输出。
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const sources = {};
function loadSource(file, sanitizerUrl) {
  const source = readFileSync('app/entry/src/main/ets/' + file + '.ets', 'utf8');
  sources[file] = createHash('sha256').update(source).digest('hex');
  let js = stripTypeScriptTypes(source, { mode: 'transform' });
  if (sanitizerUrl) js = js.replaceAll("'./Sanitizer'", "'" + sanitizerUrl + "'");
  return 'data:text/javascript;base64,' + Buffer.from(js).toString('base64');
}
const { PowerPolicyEngine } = await import(loadSource('core/PowerPolicyEngine'));
const { EventLogBuffer } = await import(loadSource('common/EventLogBuffer', loadSource('common/Sanitizer')));

// 1. 模拟屏幕关闭时的流量输入，仅在返回了调度请求时模拟后续定时器。
// externalAfterQuietMs 表示测试框架额外送入的一次外部事件，独立于策略自身的定时器。
function screenOff(deltas, externalAfterQuietMs = 0) {
  const origin = 100000;
  let elapsed = 0;
  let rx = 0;
  let tx = 0;
  let last = 0;
  let step = 0;
  const history = [];
  function evaluate(event, rxDelta, txDelta) {
    const activity = PowerPolicyEngine.evaluateTrafficActivity(
      rx + rxDelta, tx + txDelta, rx, tx, last, origin + elapsed, false, true, step
    );
    rx += rxDelta;
    tx += txDelta;
    last = activity.nextLastTrafficActiveAtMs;
    step = activity.nextCooldownStep;
    const decision = PowerPolicyEngine.evaluate({
      isUiVisible: false,
      isScreenActive: false,
      systemPowerMode: 600,
      thermalLevel: 0,
      hasActiveTraffic: activity.hasActiveTraffic,
      isPhysicalNetworkAvailable: true,
      userBaseMemLimitMb: 40,
      allowFreeOsMemoryOnDrop: true
    });
    assert.equal(activity.deltaBytes, rxDelta + txDelta);
    history.push({
      event, atMs: elapsed, rxDelta, txDelta, trickleIgnored: activity.trickleIgnored,
      scenario: decision.scenario, memLimitMiB: decision.effectiveMemLimitMb,
      goGc: decision.effectiveGoGc, nextStep: step,
      nextCheckMs: activity.shouldScheduleIdleCooldown ? activity.idleCooldownDelayMs : null
    });
  }
  for (const [rxDelta, txDelta] of deltas) {
    if (history.length > 0) {
      const next = history.at(-1).nextCheckMs;
      if (next === null) break;
      assert(next > 0);
      elapsed += next;
    }
    evaluate(history.length === 0 ? 'screen_off' : 'timer', rxDelta, txDelta);
  }
  if (externalAfterQuietMs && history.at(-1).nextCheckMs === null) {
    elapsed += externalAfterQuietMs;
    evaluate('injected_external_event', 0, 0);
  }
  return history;
}

const power = {
  smallTrickle: screenOff([[8192, 0], [312, 156]]),
  boundary: screenOff([[4096, 0], [1024, 1024], [1023, 1024]]),
  sustainedThenQuiet: screenOff(Array.from({ length: 4 }, () => [8192, 0]), 60000)
};

// 2. 通过与 ProbeBridge 相同的签名和判断机制，逐个改变一个字段。
// 其他字段保持不变。这些变体仅用于区分签名依赖，不能解读为真实计数器时序。
const base = {
  note: 'ui_sync_metrics',
  updatedAtMs: 100000,
  coreMetrics: {
    sessionId: 1, running: true, startCount: 1, uptimeMs: 60000,
    sampledAtMs: 100000, numGoroutine: 19, numGc: 7, freeOsDebouncedCount: 0,
    forcedFreeOsCount: 1, activeConnections: 1,
    connectionLifecycle: {
      stream: { active: 1, closedOffline: 0, maxLiveAgeMs: 60000 },
      packet: { active: 0 }, flow: { active: 0 }, halfClosedActive: 0, staleReclaimed: 0
    }
  }
};
const snapshots = {};
for (const key of [
  'updatedAtMs', 'coreMetrics.sampledAtMs', 'coreMetrics.numGoroutine',
  'coreMetrics.uptimeMs', 'coreMetrics.startCount', 'coreMetrics.freeOsDebouncedCount',
  'coreMetrics.connectionLifecycle.stream.closedOffline',
  'coreMetrics.connectionLifecycle.stream.maxLiveAgeMs',
  'coreMetrics.connectionLifecycle.stream.active', 'coreMetrics.forcedFreeOsCount',
  'coreMetrics.numGc', 'note'
]) {
  const buffer = new EventLogBuffer();
  const decide = snapshot => buffer.shouldWriteSnapshot(
    'ext_snapshot', EventLogBuffer.buildExtensionSnapshotSignature(snapshot)
  );
  assert.equal(decide(base), true);
  assert.equal(decide(base), false);
  const copy = structuredClone(base);
  const parts = key.split('.');
  const prop = parts.pop();
  let target = copy;
  for (const name of parts) target = target[name];
  target[prop] = prop === 'note' ? 'power:SCREEN_OFF_IDLE' : target[prop] + 1;
  snapshots[key] = decide(copy);
}

if (process.argv.includes('--check-baseline')) {
  assert.equal(power.smallTrickle[1].trickleIgnored, true);
  assert.equal(power.smallTrickle[1].scenario, 'SCREEN_OFF_IDLE');
  assert.equal(power.smallTrickle[1].memLimitMiB, 28);
  assert.equal(power.smallTrickle[1].goGc, 25);
  assert.deepEqual(power.boundary.map(x => x.trickleIgnored), [false, false, true]);
  const [start, first, second, third, injected] = power.sustainedThenQuiet;
  assert.deepEqual([start, first, second, third].map(x => x.nextCheckMs), [20500, 60000, 180000, null]);
  assert.equal(third.scenario, 'SCREEN_OFF_ACTIVE_TRAFFIC');
  assert.equal(injected.event, 'injected_external_event');
  assert.equal(injected.scenario, 'SCREEN_OFF_IDLE');
  assert.deepEqual(Object.keys(snapshots).filter(k => snapshots[k]), [
    'coreMetrics.connectionLifecycle.stream.active', 'coreMetrics.forcedFreeOsCount',
    'coreMetrics.numGc', 'note'
  ]);
}
console.log(JSON.stringify({
  kind: 'offline_simulation',
  referenceCommit: '4904a19c4400a2d5e78545d0cdaf15f33c54f344',
  sourceSha256: sources,
  notes: [
    '离线逻辑模拟，未运行完整扩展和系统调度器，无法据此推算真机唤醒次数或耗电。',
    '时间均为模拟毫秒，nextCheckMs 表示距下一次检查的时间，null 表示本次未安排后续检查。',
    'injected_external_event 是停流后人为注入的事件，不能算作自动降档。',
    'snapshotWriteWhenOnlyFieldChanges 为写入决策，false 表示仅该字段变化不会触发写入。'
  ],
  power,
  snapshotWriteWhenOnlyFieldChanges: snapshots
}, null, 2));
