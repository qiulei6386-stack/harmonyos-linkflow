# 2026-12-22 双内核合并复核

本次以 `adb792bea2b0e85a84119b368be95807c8fc3b81` 为基线，合并 mini-box 多协议和传输适配、共享地址统计、休眠负载策略、退出回调和三项修复。默认内核仍为 sing-box。**本轮仅做离线与本机回环验证。AnyTLS 额外竞态检测仍有失败，锁屏后扩展退出的原因仍待真机取证。**

[合并版统计](results.csv) · [第一次复核](first-review.md) · [初次统计](first-results.csv) · [Linux 开发与回归记录](../2026-12-22-adb792b-followup/README.md) · [上轮双内核真机数据](../2026-12-22-dual-core/README.md)

## 三处可重复的故障

在含后续 WebSocket 改动的交接版中加入相同用例，分别验证修复前后行为。

| 场景和复现源码 | 修复前 | 合并版 |
| --- | --- | --- |
| [查询先于退出回调](../../../core/linkflow-singbox/pkg/engine/exit_first_test.go) | 管道 EOF、坏描述符各 10 轮都被记成普通后端故障，回调迟到也无法纠正 | 先发布首个失败原因，再标记停止。两组各 10 轮均保留正确原因，避免错误重启 |
| [首次 DNS 无响应](../../../core/mini-box/dns_first_test.go) | 第一条连接持续静默，10 轮连续请求均未换到健康连接，空闲 11 秒对照均恢复 | 首次仍耗尽 5 秒预算。第 2、3 次用时 400 和 100 毫秒，10 轮通过。时间来自虚拟时钟 |
| [内网次出口校验](../minibox_multi_exit.test.mjs) | 应用为服务生成内网次出口配置，Go 拒绝启动 | 应用提前提示换用公网地址。允许符合条件的主节点，不误拒未使用的节点。多出口组 12 项通过 |

[共享 DNS 并发排空](../../../core/mini-box/dnswire/retire_unanswered_test.go) 与短期限调用者的保护各通过 10 轮。只有用完解析器预算且从未收到答复的连接才停止接收新查询，保留原有并发请求。退出桥接的[本机 NAPI 复现](../2026-12-22-core-exit/README.md)也通过，EOF 只通知一次，主动停机和清除监听后保持静默。

## 仍需处理的 AnyTLS 竞态

常规构建的互通用例通过。默认竞态模式会跳过 7 项 AnyTLS 用例，因此另行显式开启，运行 5 轮共 35 次，34 次通过，1 次在 [TestMiniAnyTLSStreams](../../../core/linkflow-singbox/pkg/engine/mini_anytls_interop_test.go#L228) 失败。第一次复核采用另一组测试，结果分别保留，不能叠加作为失败率。

| 路径 | 脱敏调用栈 |
| --- | --- |
| 写 | sing-anytls v0.0.11 的 session/stream.go 第 72 行，closeLocally，由 recvLoop 触发，测试服务端第 127 和 160 行 |
| 读 | 同文件第 56 行，Stream.Write，由测试服务端 NewConnectionEx 第 72 行触发 |

两个栈均落在本地模拟服务器使用的库里。后续要分别验证服务端关闭和客户端在途读写、按流和会话级别检查关闭顺序，保留竞态检测和互通断言。现有证据不足以推断真机客户端发生同一竞态或因此退出。

## 合并版验证

macOS arm64，Go 1.26.12，Node 24.14.1，sing-box v1.14.9，鸿蒙 API 26。含后续传输适配的交接副本有 127 个文件改动，再合入 11 个文件的增量，其中 8 个与交接改动重合，合计 130 个源文件、测试及开发记录，另加本目录和索引。

- 应用层 1,249 项通过。两阶段验证脚本、Go 静态检查通过。
- mini-box 竞态检测 185 项通过。引擎与 minitun 常规 184 项通过、跳过 1 项，默认竞态检测 177 项通过、跳过 8 项。跳过的是子进程辅助入口，以及竞态模式下另行运行的 7 项 AnyTLS 测试。均按顶层用例计数。
- 同网软重置连续 30 次通过。Linux 开发记录中曾有间歇失败，仍保留观察。
- [共享地址模型](../../../core/mini-box/lease_program_test.go)以 9 个出口、两种模式合计 60,000 步检查跨网有效期及选择。[休眠模拟](../../../core/linkflow-singbox/pkg/engine/sleep_workload_test.go)与[恢复传输](../../../core/linkflow-singbox/pkg/engine/sleep_traffic_resume_test.go)检查休眠负载和档位。macOS 夹具使用带缓冲的字节流模拟 TUN 字节计数，不验证数据报边界。
- ARM64 未签名 HAP 编译成功，58,569,756 字节。检查包名、ArkTS 字节码、NAPI、随包内核、11 个必要符号、退出回调、TLS 描述符及网卡枚举释放标志。未上传任何二进制、签名、节点或设备日志。该构建的 SHA-256 为 `34ba59727d4c11d653f2fc77e02c75be9e954e0e4e34af002ad45931f15ec7e5`。

## 如何复跑

用独立克隆及其自身 Git 历史运行自检。保持 Git 元数据与其他工作区隔离。先按仓库构建说明用固定版本源码构建原生内核。下面从仓库根目录运行，临时模块文件沿用构建生成的依赖和校验清单。所需依赖均需已缓存，互通测试仅使用本机回环。

```sh
python3 -B scripts/verify_stage1.py
python3 -B scripts/verify_stage2.py
node --test --test-concurrency=5 tests/stage1/*.test.mjs tests/stage2/*.test.mjs
(cd core/mini-box && go vet ./... && go test -race -count=1 ./...)
cd core/linkflow-singbox
export GOWORK=off GOPROXY=off
tmp=$(mktemp -d)
export MOD="$tmp/verify.mod"
sed 's|replace linkflow.local/mini-box => ./mini-box$|replace linkflow.local/mini-box => ../mini-box|' build/ohos_work/go.mod > "$MOD"
cp build/ohos_work/go.sum "$tmp/verify.sum"
tags=singbox,with_gvisor,with_quic,with_utls,with_wireguard,with_embedded_certificate
go vet -modfile="$MOD" -tags "$tags" ./pkg/engine ./pkg/minitun ./cmd/libsingbox
go test -count=1 -modfile="$MOD" -tags "$tags" ./pkg/engine ./pkg/minitun
go test -race -count=1 -modfile="$MOD" -tags "$tags" ./pkg/engine ./pkg/minitun
go test -race -count=10 -modfile="$MOD" -tags "$tags" -run '^TestMiniExitCauseSurvivesMetricsFirst$' ./pkg/engine
LINKFLOW_ANYTLS_RACE=1 go test -race -count=5 -modfile="$MOD" -tags "$tags" -run '^TestMiniAnyTLS' ./pkg/engine
```

## 真机验证待办

先核对锁屏第 60 至 176 秒间的进程、隧道及异常退出记录。把扩展进程退出、核心退出、系统收回隧道和网页无法联网分开判断。系统收回隧道或用户主动停止后不自行重建 VPN。保留原配置，按同机、同节点、同规则对照两核。唤醒后先验证浏览器的新请求，再打开 LinkFlow。记录恢复耗时、连接和 FD 回落、后台 CPU 和唤醒次数。USB 诊断与拔电对照分开，不能据模拟负载推断续航改善。
