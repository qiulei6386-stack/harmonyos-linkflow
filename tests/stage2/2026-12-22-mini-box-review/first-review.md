# LinkFlow 双内核复核 · 2026-12-22

**建议保留 sing-box 为默认内核，先用候选版做双内核真机对照。** 本轮离线复核发现三处可稳定复现的问题，候选补丁均已通过回归。仍需实机定位此前锁屏 60 至 176 秒之间扩展进程消失的原因。

本页保留第一次复核数据。此后又合入后续传输改动，最终结果见[合并版报告](README.md)和[初次统计](first-results.csv)。

## 修复前后

| 场景 | Claude 交接版 | 候选版及边界 |
| --- | --- | --- |
| 状态查询先于退出通知 | 真实管道 EOF 和模拟坏描述符各 10 次都被记成一般后端故障。迟到回调也未纠正，可能错误触发恢复 | 先保留首个错误，再公布停止状态。两类各 10 次均正确保留原因，主动停止和清理监听不产生误报 |
| DNS 新连接从未返回首答 | 连续请求时，替代连接可用仍连续三次各等 5 秒，10 轮均复现。空闲 11 秒的对照组能恢复 | 首次仍会等满 5 秒，随后停止复用这条静默连接。10 轮中第 2、3 次分别用时 400、100 毫秒，均为虚拟时间。短期限调用和已有并发请求单独验证，各 10 轮通过 |
| 智能分流指定内网节点 | 应用生成次出口配置，Go 层拒绝，连接准备阶段与启动结果不一致 | 在输出实际次出口前提示换用公网地址，不擅自直连。保留内网节点作为主节点的既有能力，不影响未被使用的节点。多出口组 12 项通过 |

这些修复可减少错误恢复、重复等待和无效启动。系统确实撤销 TUN 时沿用 Claude 的处理，显示连接失效并等待用户重连，避免与手动断开或其他 VPN 冲突。普通网络波动仍按原策略有限恢复。没有证据可以把上次扩展进程消失归因于上述三项。

## 智能分流、保活与耗电

- 共享地址统计用当前网络的有效期判断，旧网保护期单独保留。九出口、两种模式合计六万步的路由测试通过。该用例验证选择及统计逻辑，无法代替真机的实际出口验证。
- mini-box 在原有 VLESS REALITY 和 Trojan 基础上加入部分 Shadowsocks、VMess、Hysteria2、TUIC、AnyTLS 组合。各协议的传输与地址类型仍有限制，不能承诺所有订阅均可切换。
- 休眠时流量升档门槛调整为 10 秒内 1 MiB。八小时虚拟时钟的七类负载测试通过。Claude 报告中分段听歌场景的定时唤醒从 1,920 次降到 0，仅代表该模型中这组定时器。尚无新增拔电数据。
- 本机 macOS 的模拟 TUN 在突发写入时曾报缓冲区不足，开启竞态检测后还发生写超时。仅对 macOS 测试改用带缓冲的流式套接字，字节量、时间窗、内存档位和断言保持不变。此项验证流量触发行为，不能验证真机包边界。C++ 回调夹具也做了 macOS EOF 适配。

## 验证与未决事项

1. 交接版与候选版都通过 HarmonyOS API 26 ARM64 未签名 HAP 构建。候选 HAP 为 58,525,245 字节，SHA-256 为 `993997474dded47eb36f1c38f943f188047f17e2b26f37fe4ec3904b9247e4bf`。已核对包名、ArkTS、NAPI、随包动态库、11 个必要导出符号、退出回调、TLS 描述符和网卡枚举资源释放标志。未签名、未安装、未上传。
2. 两阶段脚本、Go 静态检查通过。候选应用层测试 1,249 项通过。mini-box 竞态检测 185 项通过。engine 与 minitun 常规 177 项通过，跳过一个子进程入口。默认竞态模式 170 项通过，另跳过该入口及 7 项 AnyTLS 用例。
3. **额外启用 AnyTLS 竞态测试后未全绿。** 三轮共 24 次，23 次通过，`TestMiniAnyTLSStreams` 失败一次。两条调用栈落在模拟服务端的 `sing-anytls v0.0.11/session/stream.go` 第 56、72 行，涉及写入和关闭。普通互通测试通过，仍需继续隔离服务端与客户端。不能据此认定手机端崩溃。
4. 同网软重置本机竞态复跑 30 次通过。Claude 报告记载其他环境出现过间歇失败，继续保留观察。另需评估 `crash_report.go` 保存原始崩溃文本的处理。当前在下次启动才提取类别，64 KiB 限制只约束读取。公开测试前建议核实原文保留策略与用户可控的清理方式。

## 本地复核方法

复现源码已随合并版提交。[合并版报告](README.md)列出了文件和环境准备方法。

```sh
python3 -B scripts/verify_stage1.py
python3 -B scripts/verify_stage2.py
node --test --test-concurrency=5 tests/stage1/*.test.mjs tests/stage2/*.test.mjs
(cd core/mini-box && go vet ./... && go test -race -count=1 ./...)
cd core/linkflow-singbox
tags=singbox,with_gvisor,with_quic,with_utls,with_wireguard,with_embedded_certificate
go vet -modfile="$MOD" -tags "$tags" ./pkg/engine ./pkg/minitun ./cmd/libsingbox
go test -modfile="$MOD" -tags "$tags" -count=1 ./pkg/engine ./pkg/minitun
go test -race -modfile="$MOD" -tags "$tags" -count=1 ./pkg/engine ./pkg/minitun
LINKFLOW_ANYTLS_RACE=1 go test -race -modfile="$MOD" -tags "$tags" -count=3 -run '^TestMiniAnyTLS' ./pkg/engine
```

## 真机复测顺序

等用户通知后，先保留前次脱敏退出原因，再在同机、同规则、同节点、仅华为浏览器的条件下对照。记录锁屏前、60 秒、176 秒之后和更长空闲期的扩展状态、隧道状态、FD、CPU 与内存。唤醒后先发新的浏览器请求，再看 LinkFlow，避免界面重开掩盖断联。记录首请求、切网恢复时间、断开后 FD 回落及是否误重启。耗电另做同设备、等时段、相似信号与负载的拔电对照，USB 只用于诊断。
