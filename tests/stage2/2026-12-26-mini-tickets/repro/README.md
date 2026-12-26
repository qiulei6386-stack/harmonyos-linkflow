# 复测方法

## 离线核对

在报告目录执行 `python3 -B verify.py`。该步骤只读文件，核对源码补丁和导出数据，不能替代重新编译或在手机上复测。SHA256SUMS 覆盖除清单本身之外的文件。代码树和二进制的哈希见 build.json。

## 从源码运行

在 53b945067b5b74fd39d2f3bca0a5092fe78a81cf 的干净检出上用 `git apply --index` 应用 mini-tickets.patch，核对 `git write-tree`。依照项目文档准备 Go 模块、HarmonyOS 工具链和 Linux 测试环境。复现材料是辅助脚本，不含工具链、第三方可执行文件或设备数据。不要在有真实业务流量的网络命名空间运行 TUN 测试。

- 在 core/mini-box 运行 `go test -race ./...` 和 `go vet ./...`。单独比较 policy 包的 BenchmarkAppNames，用当前测试源码和两版 policy.go 轮换 6 次，每次至少 160 毫秒。bench.go 是 queued_prefix_test.go 的临时替换文件，在 go test 的 overlay 中覆盖对应路径即可，避免将两个同名测试同时编译。
- 在 core/linkflow-singbox 的宿主测试模块使用标签 singbox,with_gvisor,with_quic,with_utls,with_embedded_certificate。运行 pkg/minitun 与 pkg/engine 的竞态测试。宿主为 macOS ARM64，采用项目已有的 gVisor 宿主兼容替换。引擎按顶层名称切成三组，覆盖清单与 go test -list 输出一致。额外指定 `-run '^Test(QueuedPrefix|HalfQuiet|RadioWaiter)' -count=30` 验证临界时序。Linux 专属的 TUN 用例单独在 Linux ARM64 隔离环境执行。
- 使用 Linux ARM64 测试程序时，先确认 unshare 用户与网络命名空间可用，能创建设备和回环连接。为每轮准备独立目录与 testdata/app_documents.json。不要复用不同批次的输出目录。
- 短连接每条记录使用不同的测试进程。为两侧准备 before 和 after 目录。before 使用基线，在测试目录引入与候选一致的 mini_transport_interop_test.go、tcp_lost_connection_test.go 仅作握手计数。两边均用 fixture.py 在临时副本中修改 memory_scenarios_linux_test.go，加入同样的分流规则和路由计数。编译各自的 engine.test，在各侧生成覆盖程序、场景源文件、app_documents.json 的 input.sha 以供 sha256sum -c 校验。guest.sh 的三个位置参数为配对数、on 或 off、short。输出为 base64 打包的测试结果，解包后用 score.py 传入目录、配对数和 short。results.csv 的 base0 与 new0 对应第 0 对。diagnostic.py 在场景副本生成诊断 overlay，diag-guest.sh 和 diagnostic_score.py 仅用于独立的分配测量，不应与普通计时混合。
- radio-guest.sh 需要独立目录中的 engine.test、app_documents.json 及 inputs.sha。长窗使用 long，单核竞争使用 pressure。带票据组在清除测试环境变量后额外导出 LINKFLOW_NODE_TICKETS=1、LINKFLOW_COUNT_TLS=1。把结果解包到独立目录后，向 collect_radio.py 按顺序传入长窗、单核竞争和开启票据的单核竞争目录，其输出为 locks.csv。使用每组的判定字段核对结果，不能仅依据脚本退出状态。故障注入用 stall.py 传入 core_radio_waiter_test.go，生成单独 overlay，勿混入生产构建。使用带票据的 quick 模式，采用 collect_delay.py，预期返回码为 1 且每行 status 为 failed。范围只覆盖受控接收延迟。
- 四核分流统计口径和原测试环境见 [上一轮复测方法](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/53b945067b5b74fd39d2f3bca0a5092fe78a81cf/tests/stage2/2026-12-26-mini-latency/METHOD.md)。导出档只含聚合计数与去标识化的样本行号。
