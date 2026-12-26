# 复核方法与限制

## 版本

基线为 GitHub develop 的 [8b3cf90](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/8b3cf90be8ad4535ef807a5d4a510df788831f95)。根目录指本地最终候选。仅对基线应用一次根目录的 mini-latency-sleep.patch 即可获得全部 11 个文件的改动。preliminary 子目录记录中间过程，其中的版本有取消竞态，勿安装或分发。final-step.diff 只描述中间版到最终候选的差异。validation.json 列出 Git 源码树与每个二进制的 SHA-256。所有对照都使用同一份合成应用配置。

在干净的基线副本上，分别用 git apply --check、git apply --index 和 git write-tree 复核补丁可用性与结果树。验证数据包只需在当前目录执行 python3 -B verify.py，建议使用 Python 3.9 以上。脚本离线检查文件校验和、测试汇总、分流差分、锁屏时段与配对测速。运行原始测试还需要项目的 Go 依赖、系统工具链与 Linux TUN 支持。

## 验证

macOS arm64，Go 1.26.12。mini-box 模块运行 go test ./...、go test -race ./...、go vet ./...。应用适配层使用 singbox、with_gvisor、with_quic、with_utls、with_embedded_certificate 标签，复用项目本地依赖。macOS arm64 的 gVisor 竞态测试使用测试专用汇编寄存器适配。测试适配未写入应用或源码补丁。列出可见引擎测试后分三组检查，每个顶层只运行一次，按组核对无缺项。统计 pass 含子测试，top_pass 单列顶层，跨套件有重叠。竞态模式跳过 Vision 关闭用例和崩溃子进程入口。普通模式补跑 Vision 与崩溃记录父测试，子进程由后者启动。开发中发现的模拟计数器和计时器读取竞态已在测试中改为原子操作与持锁读取。失败轮次没有计入通过数。

独立干净副本运行两个阶段检查、应用回归和未签名 HAP 编译。OHOS Go 1.26.5，ARM64，检查 ELF TLSDESC，并逐字节对比 HAP 内置 libsingbox.so 和本次剥离符号后的文件。构建有 entry 版本格式、编译参数及弃用等警告，未修改发布版本。没有签名、安装或连接真机。

## 智能分流

分流基准使用实际应用 CIDR 规则，详见 regional.md。Linux ARM64 隔离网络命名空间中回放固定 DNS 记录。89、12、709 条样本分批跑 MINI-BOX、sing-box、mihomo 两种配置和 Xray 两种配置。4,860 为六组执行次数，样本有重复。评分按上轮去重规则计算，301 条国内和 472 条海外，另 25 条中性样本不计分。route-deltas.csv 的 missing 是该批没有出口的数量，exit_changed 是与基线不同的数量。海外域名在国内解析器的非 SOA 查询单独统计。queries.csv 只含有差异的匿名序号与计数，保留对照信息，不含真实 DNS 记录。preliminary/dns-repeat.csv 的 3 对重放使用中间版，第一次启动缺少离线夹具，补齐后才开始计数。最终候选只比中间版新增取消检查和对应回归。

## 真实协议回环与请求成本

sing-box.md 和 zz_crossing_test.go.txt 提供 Hysteria2 跨清理时限的复现。原测试用例未改断言。lock-windows.csv 为最终候选普通模式及竞态模式各自的实际包计数。另在隔离 Linux 内核执行 TCP 连接观察、应答、反复切网和关闭的回环测试，见 preliminary/linux-tcp.csv。中间版与最终版的 TCP 观察代码相同。

测速使用 ARM64 Linux 虚拟机、隔离网络、TUN、Go 的普通 Trojan TLS 客户端和本机模拟节点。两版都应用 named-fixture.patch，选用 overseas_proxy 和一条命名代理规则、一条直连规则。夹具不代表整套生产规则或其他协议。每轮预热 21 条 TCP 和一次 DNS，然后串行 400 次，各返回 12 KiB。页面场景 15 页，每页并发 40 个请求，各返回 64 KiB。每轮核对具名路由 421 或 621，其余为零。协议会话票据由模拟节点开关控制，客户端没有降低 TLS 参数。运行 TestCoreDuel 的 requests_in_a_row 和 page_of_40_requests 两项，LINKFLOW_DUEL=1，LINKFLOW_DUEL_CORES=mini-box，票据组另设 LINKFLOW_NODE_TICKETS=1。两个二进制逐轮交替先后次序。每对用两侧的同名指标比较，pct 比较两列中位数，wins 为新版严格更低的轮数。paired_median_pct 为逐对相对变化的中位数。P95 是各轮第 95 百分位的中位数。未按快慢筛样。

分配诊断叠加 named-diagnostic.patch，单独运行 TestNamedAllocDiag。TotalAlloc 和 Mallocs 取内核子进程计数差值，含少量运行时成本。字节数反映累计分配，不能当作 RSS 或耗电值。中间版的测速两批均有其他检查并行，第一批部分与 DNS 回放重叠，第二批与重新构建和补测重叠。最终配对测速等上述编译、引擎和应用回归结束后执行，模拟空闲观察仍可能并行，测量包括调度与本地 TLS 握手。measurements.zip 只保留测量行、具名计数与通过标志。

## 模拟锁屏

TestLockedRadio 对两核分别启动 global_proxy、普通 Trojan 及 Hysteria2。每组 6 条等待连接，预热后设为 screen_off，等待 15 秒，再观测 240 秒。第 200 秒触发一次消息，结束复查所有连接。丢失计数为应用读取失败次数，迟到为 5 秒未收到完整回复。两次包相隔超过 10 秒算新的一段，每段最后一个包后追加 10 秒，合计值为活跃时间估算。unmarked_starts 表示该段开始时附近没有应用消息或重连标记。这个模型不测量功耗，系统也没有真正挂起。不会触发应用层每 30 分钟的实验任务。版本列 finaldown 为基线，latency26 是相应目录的候选。每组独立命名空间，虚拟机 CPU 与调度共享。

## 模拟日志复核

[24 份锁屏模拟日志](radio-windows.zip) 分为 preliminary、loaded、retest 三组，每组含新旧两版、两核、两协议。仅保留测试起止、流量时间段与计数，预热失败时删除含拨号端点的原始报错，阶段见 loaded-run.csv。中间版与最终版的不同只涉及 MINI-BOX 的取消检查及对应测试。执行 verify.py 会读取全部日志并和表格对照。核对成功表示数据一致，异常记录仍保留。

另可解压日志后运行 `python3 -B check-radio.py retest/*/*.log`。每个文件限一个内核、一次四分钟观察。该脚本会核对测试状态、分段合计和读取失败及超时计数。对 loaded 目录执行时应返回非零，因为两组未完成、四组计数异常。测试中消息超过五秒会主动关闭连接，等待线程随后可能因关闭而读失败，两个计数不能相加当作独立故障数。
