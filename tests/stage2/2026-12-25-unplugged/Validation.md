# 12 月 25 日合并、复现和验证

[过夜观察](README.md) · [完整源码提交](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/9649e700d456d2c706976ecdf63574ad377c759c) · [下载源码补丁](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/9649e700d456d2c706976ecdf63574ad377c759c.patch) · [保活开关验证](../2026-12-25-keep-without-notice/Validation.md)

## 两份构建

- 24 日晚实测的是当晚签名包。25 日在 GitHub 的 `04c4c0adcd382abe0c005e61bbbd1074e69b6641` 上合入 Claude 的改动与本地复核修复。与前一次收到的 Claude 快照相比，最后一版新增或修改 58 个文件，涵盖 [MINI-BOX 转发](../2026-12-25-mini-box-forwarding/README.md)、[保活与通知](../2026-12-25-keep-without-notice/README.md)及测试。原始 Linux 跑分由开发阶段记录，本次没有重新测量手机性能。
- 从 GitHub 基线计算，源码提交共 181 个文件。用完整差异在干净基线上重放，结果树为 `9b46f52538ff419b2bda0efc9384b37e09480d4a`。可在干净检出基线上运行 `git apply --index <补丁文件>` 后用 `git write-tree` 核对。报告作为后续文档提交，不参与源码树比较。
- 源码保持正式包名。ARM64 原生库通过 TLSDESC、导出接口及网络接口释放检查。DevEco 离线构建了正式包名未签名 HAP，另在独立目录生成原有本机身份的调试签名包。SDK 验签通过，证书、Profile、权限集合与上一安装包一致。SDK 独立剥离符号后的原生库与两包内文件一致，ArkTS 字节码已更新。签名文件及安装包没有入库。未覆盖手机、未验证本次真机升级或通过平台发布。
- 应用内首次提示和隐私政策补充了定时查询、接收方、流量和停止方式。更新同意版本，首次打开需重新确认。保留本机设置与数据的目标还需装机后比对。

## 复现与修复

1. [截断下载](../../../core/linkflow-singbox/pkg/minitun/endings_test.go)。模拟收到 100,000 字节后返回意外 EOF，包含底层直接返回和上层包装的两种错误。原中继把两者都报成正常结束，两个新增断言均失败。现在只对正常 EOF 正常收尾，截断时报告连接中止。定向复跑 20 轮通过。
2. [空闲连接](../../../core/linkflow-singbox/pkg/minitun/payload_test.go)。底层复用的读取器可能保留最后一次写入使用的 32 KiB 缓冲。写完即清除对数据源的引用，覆盖完整、部分和阻塞写。测试保留 40 KiB 上限。200 个空闲连接的主机样本中，竞态构建每连接两端合计从约 45 KiB 降至 35 KiB，普通构建合并后约 32 KiB。测的是 Go 堆及栈差值，不可换算为整机常驻内存或续航。
3. [断网恢复](../../../core/linkflow-singbox/pkg/engine/mini_failed_lookups_test.go)。macOS 模拟 TUN 在短时返回 64 个应答时丢包，曾只观测到 57 个连接。测试夹具将本地接收队列设为 256 KiB，两项用例连续 8 轮通过。没有放宽 64 个应答的断言，未调整手机缓冲。停传测试改成确认进入阻塞后才采样，另给测试代码读取并发查询计数加锁。
4. [重连](../system_end_reconnect.test.mjs)和[备用节点](../../../core/linkflow-singbox/pkg/engine/node_failover_test.go)。用户关闭自动恢复、结束当前会话、撤回备用授权后，旧查询和在途探测不能重启过期会话或触发旧选点。保活请求额外核对当前授权与偏好，评估开关效果时要看真实执行量。

## 验证结果

计数按各套件自身的测试或子测试事件统计，普通与竞态构建有重复覆盖，不能相加当成独立场景。

| 范围 | 结果 |
|---|---|
| 干净源码上的 Stage 1 和 Stage 2 检查 | 均通过 |
| 应用层 Node 24.14.1 | 2,075 通过，0 失败，0 跳过 |
| Go 1.26.12 独立 mini-box 竞态 | 568 通过 |
| 双内核 engine，普通构建 | 1,238 通过，1 跳过 |
| 双内核 engine，竞态构建 | 1,215 通过，2 跳过 |
| MINI-BOX minitun | 普通及竞态各 132 通过 |
| Go 静态检查、主机原生桥接 | 静态检查通过。两个内核在桥接模拟环境中均收到启动前的选点指令。 |

**竞态环境限制**　首次在 macOS ARM64 上使用原始 gVisor 的竞态构建遇到工作线程空转、超时和内存断言失败。定位到 `github.com/sagernet/gvisor v0.0.0-20260727.0-sing-box-mod.1` 的 `pkg/sync/race_arm64.s`。在隔离的测试副本中，`RaceUncheckedAtomicCompareAndSwapUintptr` 读取 new 参数的指令由 `MOVD new+16(FP), R1` 改为 `MOVD new+16(FP), R2`，以保留旧值寄存器。双内核竞态结果来自这份仅测试用的覆盖。普通构建、原生库、手机包及原始依赖缓存没有此修改。原始竞态构建不能记为通过。

普通构建跳过单独运行的崩溃报告子进程入口。竞态构建还跳过该构建未启用的 Vision 场景。Linux 专属用例未在本机重跑。独立 mini-box 模块未依赖此竞态修正。

### 复核方法

- 在不含签名或构建产物的工作区运行 `python3 -B scripts/verify_stage1.py`、`python3 -B scripts/verify_stage2.py` 和下列应用套件。
- 在 `core/mini-box` 运行 `go vet ./...` 及 `go test -race -count=1 ./...`。双内核主机测试另用离线模块文件指向锁定的 sing-box、已校验的 AnyTLS 和相邻的 mini-box。竞态模式额外用 `-modfile` 指向隔离 gVisor 副本并使用上述 `-overlay`。两个包分别运行，标签为 `singbox,with_gvisor,with_quic,with_utls,with_embedded_certificate`。
- 原生构建按[构建说明](../../../docs/client-v1-build-and-verification.md)执行。对照[华为后台任务说明](https://developer.huawei.com/consumer/cn/doc/harmonyOS-faqs/network-kit-faq-0017/)核实任务用途，参照[邀请测试说明](https://developer.huawei.com/consumer/cn/doc/App/agc-help-invite-test-faq-0000002363660365/)核实外部测试流程。本次未发起 AppTest 审核。

```sh
node --test --test-concurrency=5 tests/stage1/*.test.mjs tests/stage2/*.test.mjs tests/stage2/2026-12-23-midday-retention/midday.test.mjs
python3 -B tests/stage2/2026-12-25-unplugged/verify.py
```
