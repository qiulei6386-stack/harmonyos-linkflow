// LinkFlow 6b131e2 • 从仓库根目录使用 Node 24 运行。本测试不访问网络或手机。
// 正常运行打印观察结果。加 --check 时，对已知的三个时序问题执行回归断言。
// 使用临时目录加载本地 ArkTS 源码，退出后清理本次生成的文件。
import fs from 'node:fs';
import assert from 'node:assert/strict';
import { stripTypeScriptTypes } from 'node:module';
import { tmpdir } from 'node:os';
import { pathToFileURL } from 'node:url';
import { join } from 'node:path';

const scratch = fs.mkdtempSync(join(tmpdir(), 'linkflow-recovery-'));
const tmp = pathToFileURL(scratch + '/');
process.on('exit', () => fs.rmSync(scratch, { recursive: true, force: true }));
for (const name of ['RetryScheduler', 'GradedRecoveryExecutor']) {
  const src = fs.readFileSync('app/entry/src/main/ets/core/' + name + '.ets', 'utf8');
  const text = stripTypeScriptTypes(src, { mode: 'transform' })
    .replaceAll("'./RetryScheduler'", "'./RetryScheduler.mjs'");
  fs.writeFileSync(new URL(name + '.mjs', tmp), text);
}
const { GradedRecoveryExecutor } = await import(new URL('GradedRecoveryExecutor.mjs', tmp));

// 所有场景均为单个外层会话。被测代码负责调度、去重和决定恢复级别。
// 模拟处理程序只记录收到的命令。返回 true 表示受理，L3 由单独回调通知完成。
function fixture() {
  let time = 1_000_000;
  let counter = 0;
  const queue = new Map();
  const order = [];
  const trigger = level => {
    order.push(level);
    return true;
  };
  const exec = new GradedRecoveryExecutor({
    resetOutbound: () => trigger(1),
    restartCore: () => trigger(2),
    rebuildTunnel: () => trigger(3),
    onTerminalFailure: () => trigger(4)
  }, undefined, (fn, ms) => {
    queue.set(++counter, [fn, ms]);
    return counter;
  }, id => queue.delete(id), () => time);
  exec.startSession(1, true);
  return {
    exec, order,
    now: () => time,
    advance: ms => { time += ms; },
    next() {
      const entry = queue.entries().next().value;
      if (!entry) return false;
      const [i, [fn, ms]] = entry;
      queue.delete(i);
      time += ms;
      fn();
      return true;
    },
    confirm(verifiedAtMs) {
      return exec.confirmBusinessRecovery({
        generation: 1, coreRunning: true, tunChannelAlive: true, networkAvailable: true,
        freshBidirectionalTraffic: true, verifiedEndToEnd: true, usedDirectFallback: false,
        verifiedAtMs
      });
    }
  };
}
const result = {};
{
  const h = fixture();
  for (let i = 0; i < 100; i++) {
    h.exec.setNetworkAvailable(false);
    h.advance(10000);
    h.exec.setNetworkAvailable(true);
    h.advance(10000);
    assert(!h.next());
  }
  assert.deepEqual(h.order, []);
  result.healthy = { offline_restore_cycles: 100, recovery_commands: h.order.length };
}
{
  const h = fixture();
  for (let i = 0; i < 6; i++) {
    h.exec.reportFault(1, 'fault' + i, 'TEST', 'still_down');
    h.next();
    h.advance(5000);
    if (i === 4) h.exec.onTunnelRebuildOutcome(1, true, 'completed');
  }
  assert.deepEqual(h.order, [1, 1, 2, 2, 3, 4]);
  result.unresolved_fault = { reported_errors: 6, tiers: h.order };
}
{
  const h = fixture();
  const old = h.now() - 5000;
  h.exec.reportFault(1, 'first', 'TEST', 'upstream_down');
  h.next();
  h.advance(1);
  const accepted = h.confirm(old);
  result.pre_fault_confirmation = {
    accepted, after: h.exec.getStats().episodeStage, ms_before_fault: 5000, old_by_ms: h.now() - old
  };
}
{
  const h = fixture();
  for (let i = 0; i < 5; i++) {
    h.advance(5000);
    h.exec.reportFault(1, 'fault' + i, 'TEST', 'still_down');
    h.next();
  }
  assert.deepEqual(h.order, [1, 1, 2, 2, 3]);
  const initial = h.exec.getStats().episodeStage;
  h.exec.setNetworkAvailable(false);
  h.exec.setNetworkAvailable(true);
  h.exec.onTunnelRebuildOutcome(1, true, 'completed');
  result.delayed_l3_callback = { initial, tiers: h.order, after: h.exec.getStats().episodeStage };
}
{
  // 只推进逻辑时钟，然后检查是否有待执行的重试。没有在真机上等待一小时。
  const h = fixture();
  h.exec.reportFault(1, 'first', 'TEST', 'upstream_down');
  h.next();
  h.advance(3600000);
  result.single_report_no_further_input = {
    pending: h.next(), tiers: h.order, after: h.exec.getStats().episodeStage
  };
}
{
  // 每次都有新确认。独立故障间隔避开全局限频。
  const h = fixture();
  for (let i = 0; i < 15; i++) {
    h.advance(65000);
    h.exec.reportFault(1, 'fault' + i, 'TEST', 'recoverable');
    assert(h.next());
    h.advance(500);
    assert(h.confirm(h.now()));
    h.exec.setNetworkAvailable(false);
    h.advance(10000);
    h.exec.setNetworkAvailable(true);
    assert(!h.next());
  }
  assert.deepEqual(h.order, Array(15).fill(1));
  result.independent_recoveries = { faults: 15, tiers: h.order, after: h.exec.getStats().episodeStage };
}
{
  // 在同一代次的新故障中重新递交上一次的成功证据。
  const h = fixture();
  h.exec.reportFault(1, 'a', 'TEST', 'a');
  h.next();
  h.advance(100);
  const first = h.now();
  assert(h.confirm(first));
  h.advance(65000);
  h.exec.reportFault(1, 'b', 'TEST', 'b');
  h.next();
  h.advance(100);
  const initial = h.exec.getStats().episodeStage;
  const accepted = h.confirm(first);
  result.repeated_confirmation = { initial, accepted, after: h.exec.getStats().episodeStage };
}
{
  // L3 已受理，在收到成功回调前离线 1 秒又复网，再过 1 秒返回重建成功。
  const h = fixture();
  for (let i = 0; i < 5; i++) {
    h.advance(5000);
    h.exec.reportFault(1, 'race' + i, 'TEST', 'still_down');
    h.next();
  }
  const initial = h.exec.getStats().episodeStage;
  h.exec.setNetworkAvailable(false);
  h.advance(1000);
  h.exec.setNetworkAvailable(true);
  const beforeCallback = h.exec.getStats().episodeStage;
  h.advance(1000);
  h.exec.onTunnelRebuildOutcome(1, true, 'completed');
  h.advance(100);
  const accepted = h.confirm(h.now());
  result.overlap_rebuild = {
    initial, beforeCallback, accepted, after: h.exec.getStats().episodeStage, tiers: h.order
  };
}
{
  // 只有一次失败上报。处于待验证期间，没有后续业务成功或失败证据。
  const h = fixture();
  const events = [];
  h.exec.reportFault(1, 'only', 'TEST', 'transient');
  assert(h.next());
  for (let i = 0; i < 5; i++) {
    h.advance(10000);
    h.exec.setNetworkAvailable(false);
    h.advance(10000);
    h.exec.setNetworkAvailable(true);
    h.next();
    if (h.order.at(-1) === 3) h.exec.onTunnelRebuildOutcome(1, true, 'completed');
    events.push({ afterRestore: i + 1, stage: h.exec.getStats().episodeStage, lastTier: h.order.at(-1) });
  }
  result.unverified_fault_then_handoffs = { reported_errors: 1, restores: 5, tiers: h.order, events };
}
{
  // 刻意送入与执行器当前离线状态冲突的旧回调，仅检查执行器自己的防护。
  const h = fixture();
  h.exec.reportFault(1, 'only', 'TEST', 'transient');
  assert(h.next());
  h.advance(100);
  const stamp = h.now();
  h.exec.setNetworkAvailable(false);
  h.advance(250);
  const accepted = h.confirm(stamp);
  result.delayed_confirmation_while_offline = { accepted, after: h.exec.getStats().episodeStage };
}
console.log(JSON.stringify(result, null, 2));
if (process.argv.includes('--check')) {
  const cases = [
    ['拒绝早于本次故障的确认', !result.pre_fault_confirmation.accepted],
    ['拒绝重复使用上一个故障的成功证据', !result.repeated_confirmation.accepted],
    ['等待 L3 回调并接受随后新验证', !result.overlap_rebuild.tiers.includes(4) &&
       result.overlap_rebuild.accepted && result.overlap_rebuild.after === 'IDLE']
  ];
  for (const [label, ok] of cases) {
    console.error((ok ? 'PASS ' : 'FAIL ') + label);
    if (!ok) process.exitCode = 1;
  }
}
