# 低功耗下锁屏传输的原生降档计时器

搭配[基础实验](../offline/README.md)复现，使用 c886b0e 源码、相同宿主与模拟 TUN，先按[文件清单](../offline/SHA256SUMS)核对脚本。

## 观察

| 锁屏时仍有流量 | 发送至 Go 的模式 | 第 10 秒 | 第 22 秒 | 第 42 秒 |
|---|---|---|---|---|
| 普通模式 | screen_off_active | 计时器在 | 已降档并撤销 | 保持 screen_off |
| 低功耗模式 | power_save | 无计时器 | 保持 power_save | 保持 power_save |

两核均观察到同一结果。Go 阶段主动提供初始模式，之后没有业务流量，也不再收到 ArkTS 指令。计时器状态用真实时钟观测。只隔离测试 Go 兜底路径，无系统锁屏或电量测量。

`PowerPolicyEngine.ets` 第 277–292 行处理低功耗、系统省电或温控。若锁屏仍有流量，此分支产生 power_save。无这些条件时第 324–334 行产生 screen_off_active。扩展在 `LinkFlowVpnExtensionAbility.ets` 第 3389–3414 行处理该命令。`controller.go` 第 708–715 行只允许 screen_off_active 挂静默计时器。

基础包另一组虚拟 ArkTS 测试中，传输在第 180 秒停止，第 568.5 秒才下发 screen_off，间隔 388.5 秒。两个试验可说明低功耗路径依赖上层回调，在该条件下可能更晚进入最深空闲档。没有证据表明这是进程消失的原因，也没有测量功耗差。建议确认是否让锁屏活跃传输在低功耗下同样复用静默降档，亮屏状态保留原有策略。需防止重复计时、持续传输误降档及唤醒后回调污染。

## 复现

将 ../offline 目录另复制一份，在副本根目录执行。第一步在副本中修改测试夹具，不修改 LinkFlow。

```sh
python3 -B /path/to/lowpower/power_save_variant.py
gofmt -w fault_ab_test.go
python3 -B source_check.py /path/to/LinkFlow
bash build.sh /path/to/LinkFlow /path/to/sing-box vision
bash run.sh timer
grep '^TIMER_RESULT' timer-*.log
```

修改后的测试夹具仅用于 timer 子项。完整基础套件使用未修改的副本运行。
