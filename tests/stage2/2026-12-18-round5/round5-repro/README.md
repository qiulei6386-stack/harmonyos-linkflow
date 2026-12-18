# LinkFlow 第五轮补充复现

被测提交为 2b5c7cbdcd09902b57a7f43f0c4d50b1b396d09c。请在本机已检出的该版本仓库根目录运行。把 REPRO 改为解压目录的绝对路径。使用 Node 24、Python 3 和可运行竞态检查的 Go，复现时使用 Go 1.26.12。无需手机、节点和签名。

```sh
REPRO="/path/to/extracted/files"
node "$REPRO/stop-check.mjs"
node "$REPRO/scope-check.mjs"
python3 "$REPRO/compare_close.py"
cd core/linkflow-singbox
go test -race -count=1000 -cpu=2,4 -run '^TestSoftResetPreserves' ./pkg/engine
```

stop-check.mjs 从已检出源码提取停止、刷新、状态归并等方法。使用模拟系统查询、存储及状态机，验证首次检查时尚有 VPN、此后撤销而销毁回调未写回的顺序。late 中 after10Refreshes 和 afterExplicitOsCheck 是核心对照。脚本中的断言记录旧版本的异常表现，修复后请把预期更新为断开完成，保留显式失败分支。

scope-check.mjs 使用内存设置模拟分流确认，仅用两个示例应用。重点检查 secondExpansion 与 afterRemovingExclusion。compare_close.py 在临时目录中通过 Go overlay 调整测试的关闭顺序，未改仓库源码。waitForOutboundFirst 条件刻意让正常关闭已经完成，原停服断言会失败。附件 JSON 记录本次结果，最后一条命令执行的原测试出现的失败计数受调度影响。离线实验不能计为手机断联。
