# LinkFlow 第四轮补充复现

测试代码基线为 develop 提交 `4904a19c4400a2d5e78545d0cdaf15f33c54f344`。所有场景均为离线实验，使用内存管道、模拟时钟或模拟系统调用。没有节点、设备、签名和原始日志。请勿将模拟结果计入真机测试通过率。

在被测提交的 LinkFlow 仓库根目录执行以下命令。将 REPRO 改为本目录的绝对路径。下载压缩包时请先解压。使用 Node 24、Python 3 及支持竞态检测的 Go，实测 Go 1.26.12。Go 命令用临时 overlay 加入测试文件，仅依赖本机缓存，不修改仓库源码。

```sh
REPRO="/path/to/round4-repro"
node tests/stage2/2026-12-18-round3/recovery-timing-repro.mjs --check
node "$REPRO/recovery-integration.mjs" --check
node "$REPRO/power-snapshot-repro.mjs" --check-baseline
python3 "$REPRO/run_registry.py"
python3 "$REPRO/run_registry.py" --linked
```

| 项目 | 本次观察 | 解释 |
| --- | --- | --- |
| 第三轮原脚本 | 退出 0 | 原有三条断言通过 |
| recovery-integration | 加 --check 退出 1 | 13 个补充场景中 6 项不符合预期。去掉 --check 可单独打印模拟结果。详见同名 JSON。 |
| power-snapshot-repro | 退出 0 | 复核该提交当前行为及限制，包含长时间持续流量后停止调度的场景。修复后应重新评估预期。 |
| run_registry | 退出 1 | 在登记表中人为暂停已获得序号且未入表的连接，离线、重置、停服各 5 次均漏过第一次清理，第二次清理后归零。测试改变调度时序，不能推算真实发生率。 |
| run_registry --linked | 退出 0 | 用 sing-box 构建标签及内存管道检查真实的 LinkFlow 包装器。每批回收 24 个模拟半关闭连接，共 3 批。仅这一项将依赖桩后端的两个原版测试文件从临时视图排除。 |

最后一项需要先按仓库脚本构建过锁定的核心，默认读取 core/linkflow-singbox/build/ohos_work 的 go.mod 和 go.sum。可用环境变量 LINKFLOW_LOCAL_MOD_DIR 指向本机已生成该模块的目录，依赖缓存和对应的本地 sing-box 源码需就绪。常规 Go 和 Node 原始测试结果保存在 summary.json。macOS 缺少 Linux 风格 /proc，部分原用例失败。原版测试没有经过 overlay 处理。

另可在 core/linkflow-singbox 中运行下述命令观察关闭原因统计在并发条件下的偶发变化。复现次数随调度变化，活动连接和归因需要分别检查。

```sh
go test -race -count=1000 -cpu=2,4 -run '^TestSoftResetPreserves' ./pkg/engine
```
