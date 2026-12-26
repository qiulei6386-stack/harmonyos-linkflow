# TLS 票据、短连接与并发页面

**结论**　MINI-BOX 的本地 TCP 回包路径减少了分配。并发页面完成时间在多数配对中下降，串行短连接的慢请求仍有回退。没有修改生产环境的 TLS 设置、连接复用策略或 Go 并行度。数据来自隔离的 Linux ARM64 模拟网络，不能推算真实手机的网速或续航。

## 24 组配对

基线为 `67a5d89` 的运行代码，候选为本轮全部内核改动。两侧都使用修正后的同一组测试节点和计数代码。先后两批各 12 轮，每轮交替运行顺序，第二批从另一端开始。每次启动独立进程，使用相同的智能分流配置、模拟 Trojan 节点与本机 TUN。每进程 GOMAXPROCS 为 5。第一批期间另有离线回放任务，第二批单独复核，系统负荷并不恒定。

- 串行场景每轮新建 400 个连接，各取 12 KiB。并发场景每轮计 15 页，每页同时发 40 个请求，各取 64 KiB，等最后一个结束才算整页完成。两侧合计 48,000 个计时请求。
- [96 份进程计数](series.csv)均通过核对。每进程完整握手 1 次，串行恢复 421 次、并发恢复 621 次，包含预热与准备请求。对应的按域名选路数相同，未确定和拒绝均为零。没有跳过的进程。
- P50、P95、P99 取 400 个升序值中第 201、381、397 个。每页场景的 P50、P90 取 15 个值中第 8、14 个。表中变化计算每对的「候选 / 同轮基线 − 1」，再取中位数。耗时负值表示更快。「更快」只计严格小于。样本数量有限，尤其每轮只有 15 页。

| 指标 | 第一批配对变化 | 反向起跑批次 | 24 对合计 | 候选更快 |
| --- | ---: | ---: | ---: | ---: |
| 串行 P50 | −1.23% | +1.15% | −0.19% | 13/24 |
| 串行 P95 | +1.17% | +0.24% | +1.15% | 11/24 |
| 串行 P99 | +2.89% | +8.02% | +6.09% | 10/24 |
| 40 并发整页 P50 | −8.75% | −3.74% | −5.91% | 16/24 |
| 40 并发整页 P90 | −23.14% | −3.35% | −3.35% | 14/24 |

[完整汇总](joined.csv)同时保留两侧各自的中位数和它们的相对变化。两种统计不能互换。第一批各轮串行 P95 的中位数从 0.822 升至 0.890 ms，第二批从 3.329 降至 2.679 ms。混合两批后，分别取两侧中位数得到 1.309 和 1.640 ms，相差 +25.30%。每轮各自配对后为 +1.15%。达到 5 ms 的串行请求，第一批从 11 增至 17，第二批从 108 降到 81，每批每侧 4,800 次。当前数据不足以宣称短连接已提速。之前的 +11.7% 使用更早的基线，不能与这次的百分比相减。

串行单请求 CPU 配对变化 +0.28%，并发每页 CPU +0.84%。内核匿名内存抽样接近，并未证明实际功耗下降。线程调度等候为子进程存活线程的累计计数差，线程退出会影响估算。下一步需要分段计时来区分排队、握手和转发等待。

## 分配开销与先导试验

[回包微基准](reply.csv)只替换 TCP 回包实现，使用同步读取的模拟端点。[测试源码](reply_bench_test.go.txt)可在独立副本保存为 `core/linkflow-singbox/pkg/minitun/reply_bench_test.go`，用相同标签运行 `go test -run '^$' -bench '^BenchmarkReplyRecord$' -cpu 1 -benchtime 150ms -benchmem ./pkg/minitun`。在 macOS ARM64 上交替顺序运行六对，以下取每侧中位数。

| 每连接回包 | 分配次数 | 分配字节 | 耗时 ns |
| --- | ---: | ---: | ---: |
| 1 × 256 B | 4 → 2 | 224 → 176 | 213.25 → 153.5 |
| 4 × 3 KiB | 13 → 2 | 560 → 176 | 958.1 → 526 |
| 8 × 8 KiB | 25 → 2 | 1,008 → 176 | 3,096.5 → 2,146 |

先导 10 对只换回包路径。[串行 P95](../trial/requests_in_a_row-summary.csv)配对中位数 −13.05%，[并发整页 P90](../trial/page_of_40_requests-summary.csv)却增加 16.72%。先导结果未混入最终 24 对。

## 复核方法

在本目录执行 `python3 verify.py`，用[每轮排序耗时](timings.csv)核对分位点、慢请求个数、计时轮次和配对统计。时间单位为纳秒，排名不代表原始发起顺序。[第一批串行](first/requests_in_a_row-raw.csv) · [第一批并发](first/page_of_40_requests-raw.csv) · [第二批串行](second/requests_in_a_row-raw.csv) · [第二批并发](second/page_of_40_requests-raw.csv)。

复跑需要 Linux ARM64、可用的 TUN 与独立网络命名空间。只在两个临时源码副本上操作。以候选的 `memory_scenarios_linux_test.go`、`mini_transport_interop_test.go`、`mini_ticket_scope_test.go`、`tcp_lost_connection_test.go` 同步基线的测试环境。从仓库根目录将 `eng` 指向 `core/linkflow-singbox/pkg/engine`，用 [fixture.py](fixture.py) 处理 `$eng/memory_scenarios_linux_test.go`，再用 [series.py](series.py) 处理 `$eng`。使用 Go 1.26.12、CGO_ENABLED=0、标签 `singbox,with_gvisor,with_quic,with_utls,with_embedded_certificate`，在相应模块中执行 `go test -c -trimpath` 编译 engine 包。两侧使用同一套主机依赖。

将包含测试程序 `engine.test`、测试场景和 `testdata/app_documents.json` 的两棵目录命名为 `control` 与 `updated`，分别为这三个文件生成相对路径的 `input.sha`。在新的工作目录用 [pair-guest.sh](pair-guest.sh) 加参数 `12 both control updated` 运行，标准输出为 Base64 压缩记录。第二批在另一工作目录改用 `r+j+1` 排序。解码解包后在结果目录的 `options` 文件逐行写入上述四个参数，以 [report.py](report.py) 加结果目录路径生成每批表格。原始环境日志不随报告公开。
