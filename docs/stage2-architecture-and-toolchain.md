# 阶段二架构说明、Toolchain 锁定与验证边界（Route A：`sing-box` + 内置 TUN）

> **选型确认**：项目负责人已确认阶段二最终采用 **路线 A（`sing-box` + 内置 `sing-tun`）**，全工程遵循 **GPL-3.0-or-later** 开源许可证。不再进行路线 A/B 选型反复。关于 ClashBox（[#158](https://github.com/xiaobaigroup/ClashBox/issues/158)）、`singbox_harmony`、`TunBox`、FUNBOX 与华为官方企业 VPN 保活架构的完整对比分析，见 [clashbox-funbox-stability-research.md](clashbox-funbox-stability-research.md)；针对阶段二源码的后台稳定性与省电专项复核归档见 [stage2-background-stability-and-power.md](stage2-background-stability-and-power.md)。

---

## 1. 上游版本锁定与 OpenHarmony Go TLSDESC 工具链

| 组件 | 锁定来源 | Tag / 版本 | Commit SHA | 许可证 | 说明 |
| --- | --- | --- | --- | --- | --- |
| **`sing-box`** | `github.com/SagerNet/sing-box` | `v1.14.9` | `45705f2fd5aaece9b64ee55802b5ec04e658c6a0` | `GPL-3.0-or-later` | 核心协议、内置 TUN 与 DNS 引擎 |
| **`ohos-go`** | `github.com/star4277/ohos-go` | `v1.26.5-beta1` | `19667c7abfc332f848b5bd1f293e4aeb0e9991a9` | `BSD-3-Clause` | 支持 `GOOS=openharmony`、`GOARCH=arm64` 及 **TLSDESC** |
| **Mozilla Roots** | `with_embedded_certificate` + `certificate.store: "mozilla"` | 随 `sing-box v1.14.9` 内嵌 | — | `MPL-2.0` | 解决 HarmonyOS Go 沙箱缺少系统 CA 目录的问题 |

### 为什么必须使用 `ohos-go` + `TLSDESC` 校验？

1. 标准上游 Go 在生成 `c-shared` 动态库（`.so`）时，ARM64/Linux 目标默认使用 `initial-exec`（静态 TLS 重定位 `R_AARCH64_TLS_TPREL64` / `DF_STATIC_TLS`）。HarmonyOS 7.0 使用的 **musl libc 动态链接器在 `dlopen()` 时不兼容外部 `.so` 的 `initial-exec` TLS**，会直接抛出 TLS 解析错误并加载失败。
2. 通过 `star4277/ohos-go`（`v1.26.5-beta1`）配合 [scripts/build_libsingbox_ohos.sh](../scripts/build_libsingbox_ohos.sh) 编译，目标生成 `app/entry/libs/arm64-v8a/libsingbox.so`，随后立即执行 [scripts/verify_tlsdesc_elf.py](../scripts/verify_tlsdesc_elf.py)：
   - 强制校验 `EM_AARCH64` + `ET_DYN`；
   - 强制校验 **`DF_STATIC_TLS = false`** 且 **`R_AARCH64_TLS_TPREL64 = 0`**；
   - 校验全部 10 个 `LF_*` C-ABI 符号存在于 `.dynsym` 中。

---

## 2. 独立双进程架构（UI 主进程与 VPN 扩展进程权责分离）

```text
UI 主进程 (EntryAbility + pages/Index.ets)   ← 授权、本地配置输入、用户交互、3s 前台节流刷新
   │  ├── LaunchParam.lastExitReason / lastExitDetailInfo + HiAppEvent(APP_KILLED/BATTERY_USAGE/...)
   │  └── onPageHide() 立即停表；前台恢复自动重订阅应用内 CommonEvent 并核对原子快照
   ▼
ArkTS 核心管理层 (ets/core/，严格禁止 @kit.ArkUI 与 Record<>)
   ├── ConnectionController.ets              ← 统一串行队列 enqueueOp + 45s 连接 Watchdog + 五层联动
   ├── ConnectionStateMachine.ets            ← 完整 7 状态机 + generation 围栏 + 拒绝伪造 CONNECTED
   ├── ProfileConfigManager.ets              ← 零默认凭据模板 + 本地沙箱草稿 + MTU/TUN/DNS 防回环校验
   ├── PowerPolicyEngine.ets                 ← 6 场景独立电源模型（UI可见/亮屏/省电/热等级/活跃流量/断网）
   ├── GradedRecoveryExecutor.ets            ← 4 级分级恢复（L1 软重置 -> L2 热重启核心 -> L3 重建 TUN -> L4 人工）
   ├── NetworkEventCoalescer.ets             ← 排除 VPN 网卡、合并 149ms 突发重复、区分软 DNS/路由与硬切网
   ├── ReconnectPolicy.ets & RetryScheduler  ← 单待执行任务、指数退避、断网挂起、errorStamp 幂等
   ├── ConnectionDiagnostics.ets             ← 五层独立证据 + 7 阶段核验 + protectProcessNet 旁路守卫
   ├── EndToEndProbeService.ets              ← usingCache=false 授权端点核验（结合 TUN 双向增量复核）
   ├── NotificationCardFormatter/Service.ets ← 锁屏脱敏通知卡片（状态/阶段/时长/速率/累计/断开/重连）
   ├── TelemetryMetrics.ets & TrafficRateTracker ← 真实流量速率、开销归因、GC/RSS/FD、双时间戳 APP_KILLED
   └── NativeCoreAdapter.ets                 ← 类型安全封装 liblinkflow_napi.so
   │
   ├── 跨进程同步与低开销 IO 层 (ets/common/)
   │    ├── VpnEventProtocol.ets             ← 应用内私密 CommonEvent (bundleName + publisherBundleName + epoch 隔离)
   │    ├── EventLogBuffer.ets               ← 有上限内存缓冲 + 批量追加(O(1) APPEND) + 语义快照写去重
   │    ├── SystemDiagnosticsParser.ets      ← 严格白名单脱敏 + occurredAtMs/receivedAtMs 双时间戳解析
   │    └── ProbeBridge.ets                  ← fileIo.createWatcher 事件触发 + 字节偏移增量读取
   │
   ▼
独立 VPN 扩展进程 (ets/vpn/LinkFlowVpnExtensionAbility.ets + cpp/ + linkflow-singbox/)
   ├── 权威持有：sing-box 核心、真实 tunFd、物理 NetConnection、4 级恢复执行器、6 场景电源/热等级监听
   ├── 切网直通：Extension -> NAPI NotifyNetworkChange (刷新 C++ 物理 netId 缓存) -> Go Controller (区分软/硬重置)
   ├── 保护防回环：protectProcessNet() + 同步 OH_NetConn_BindSocket（断网快速中止无效拨号，保护失败硬中止）
   └── Go 内存/GC 调优：独立保存 userBaseMemLimitMb 与运行时生效值，仅降档触发 FreeOSMemory（支持 :nofree A/B）
```

---

## 3. 关键 P0/P1 工程修复与低功耗设计依据

1. **P0 消除网络变化重复重置核心**：
   - `ConnectionController` 不再重复向扩展回写 `RESET_NETWORK`，由 `LinkFlowVpnExtensionAbility` 单一权威监听物理 `NetConnection`（过滤 `BEARER_VPN` 与 `vpn`/`tun` 接口）；
   - `NetworkEventCoalescer` 与 Go `Controller.NotifyNetworkChange` 统一处理 `BEARER|IFACE|ROUTE_DNS_SIG`：相同状态去重，迟到旧网 `netLost` 丢弃，同网 DNS/路由变化仅执行 `SoftResetOnly`（`RouterResetCount` 递增、`InterfaceResetCount` 不递增，保留健康连接），断网时 C++/Go 侧立即进入 `networkAvailable=false` 快速中止无效拨号。
2. **P0 真实执行的 4 级分级恢复**：
   - `GradedRecoveryExecutor` 串行管理唯一待执行定时任务：`L1` 出站/DNS 软重置 -> `L2` 复用既有 `tunFd` 热重启 `sing-box` 核心 -> `L3` 有界重建 TUN（每会话最多 1 次）-> `L4` 终止重试并提示用户操作；支持 `errorStamp` 幂等、断网零拨号挂起、复网单次自动恢复及用户手动断开/撤销授权/强制停止后彻底停止恢复。
3. **P0 独立 VPN 扩展架构与 5 层真实连接核验**：
   - 落地华为企业 VPN 保活指南中的私密 `CommonEvent` 推送、前台自动重订阅、45 秒连接超时 watchdog 与无参 `Want` 重启 STOP 意图守卫；
   - 接通本地沙箱授权配置入口（默认空模板，严禁入库/进日志），保留独立 Dry-Run 诊断模式；
   - 7 阶段连接核验（未连接 / 正在建立连接 / 核心已就绪 / 正在验证 / 真实连接可用 / 空闲无流量 / 已确认断流）与 `protectProcessNet()` 旁路防误判（非默认路由、分流绕过本应用或 TUN 双向增量为 0 的 HTTP 200 一律降级为 `CHANNEL_BYPASSED`）。
4. **P1 独立 6 场景低功耗策略与 Go 内存/GC 调优**：
   - 严格区分 **UI 隐藏但屏幕亮屏**（`BACKGROUND_ACTIVE`：停 UI 刷新，保持 `normal` 完整基准内存与全速转发）与 **屏幕熄屏有业务**（`SCREEN_OFF_ACTIVE_TRAFFIC`：保护吞吐，不激进缩内存）及 **熄屏完全空闲**（`SCREEN_OFF_IDLE`：降档 `28 MiB / GOGC 25`、日志刷盘延长至 30s、停止装饰通知与可选探测）；
   - Go 侧分离 `baseMemLimitMB` 与运行时 `memLimitMB`，支持 `normal -> screen_off -> normal` 与 `normal -> power_save -> normal` 完整恢复原始基准；仅在降档跃迁时归还内存。归还时先 `runtime.GC()` 再 `debug.FreeOSMemory()`：缓冲池的内容要经过两次回收才会释放，只回收一次会留下约 5 MiB（见 `tests/stage2/2026-12-23-midday-followup/`）。进入熄屏传输档时不归还，留到传输结束，并暴露 `:nofree` A/B 开关与 `ProcessRssBytes` / `NumForcedGC` / `GcPauseTotalNs` / `GcCpuFraction` / `ForcedFreeOsCount` 供真机 DevEco Profiler Energy 实测定参。
5. **P1 后台唤醒、磁盘 I/O 与系统功耗诊断**：
   - `ProbeBridge` 将日志写盘由全量读写重写升级为有上限缓冲 + `O(1)` `OpenMode.APPEND` 批量追加与字节偏移增量读取，快照写盘按语义签名去重跳过无变化写入；
   - `EntryAbility` 捕获 `LaunchParam.lastExitReason/lastExitDetailInfo` 与 `HiAppEvent`（`APP_KILLED`/`RESOURCE_OVERLIMIT`/`CPU_USAGE_HIGH`/`BATTERY_USAGE`），严格白名单脱敏并分别记录 `occurredAtMs` 与 `receivedAtMs`，避免下次启动才送达的历史 `APP_KILLED` 被误判为新会话断流。

---

## 4. 首轮真机实测后的 P0/P1 架构演进（`e5fb8ab` 之后）

1. **HarmonyOS 7.0 TUN 兼容与安全生命周期（`ManagedTunFd` + `harmonyVPNFile`）**：
   - 真机实测确认 HarmonyOS 沙箱对 VPN fd 调用 `TUNGETIFF` ioctl 与 `Fstat` 返回 `EACCES`。现已正式吸收并加固 `harmonyVPNFile`：通过 `ManagedTunFd` 执行 `syscall.Dup` + `CloseOnExec` + `SetNonblock` 并绑定 gVisor `channel.Endpoint`，以 `sync.Once` 保证重复 `Stop()` 幂等且绝不误关系统持有的原始 `tunFd`；
   - `readPackets()` / `writePackets()` 意外退出时不再静默保留 `running: true`，而是立即回调 `Controller.ReportTunFatal()` 标记 `ERR_TUN_IO_EXITED` 与 `tunChannelAlive: false`，触发扩展进程 L2 热重启恢复；
   - 同步吸收 `verify_tlsdesc_elf.py` 对 `SHT_NOBITS`（`.bss`/`.tbss`）节区的正确边界判断，以及 `sing-box v1.14.9` 配置规范（`action: 'sniff'` 路由规则置于 `hijack-dns` 之前、移除 bootstrap DNS 冗余 `detour: 'direct'` 与弃用字段、支持 VLESS REALITY + uTLS + Vision）。
2. **修复每套接字保护与网络过量重置**：
   - 核对 `sing-box v1.14.9` `common/dialer/default.go` 与 `route/network.go` 确认：`route.auto_detect_interface: true` 是触发 `PlatformInterface.AutoDetectInterfaceControl(fd)` -> `OH_NetConn_BindSocket` 与离线拦拨（`ErrNetworkOffline`）的必要条件，同时在 `ohosInterfaceMonitor.Start()` 启动阶段即初始化物理默认网卡，避免 `NetworkManager` 启动时误入 `NetworkPause`；
   - `ApplyNetworkUpdate()` 消除原先“DNS Reset + Router Reset + InterfaceMonitor Reset”三重重复重置，并在 `OFFLINE` 时立即调用 `ConnectionManager.CloseAll()` 清理死亡套接字；`ohosInterfaceMonitor` 直接复用 `InterfaceFinder().Interfaces()` 消除重复 netlink dump；
   - `LinkFlowVpnExtensionAbility` 仅对默认路由（`isDefaultRoute === true`）与去重 DNS 生成摘要，并通过 `isDefaultPhysicalNet()` 与 `NetworkEventCoalescer` 过滤次级非默认物理网卡扰动与初始属性补齐事件；
   - 新增全脱敏数字分类统计 `FdBreakdown`（按 `tcp`/`udp`/`unix`/`netlink`/`pipe`/`eventpoll`/`anon`/`dev`/`file` 分类），用于在真机复测中精确定位切网后每一类 FD 的归属。
3. **消除 Dry-Run 误停、停服快照残留、假连接与熄屏未降档**：
   - `ConnectionStateMachine.confirmDryRunCoreReady()` 使 Dry-Run 就绪后退出 `CONNECTING`（仍严格保持 `DISCONNECTED` 不伪造 `CONNECTED`）并取消 45s watchdog；watchdog 回调在停服前二次复核核心存活状态；
   - `SystemProbeService.stopVpnProbe()` 在 `stopVpnExtensionAbility()` 完成且系统确认 `NO_VPN` 后同步将遗留 `TEARDOWN_STARTED` 快照收敛落盘为 `DESTROYED / IDLE / DISCONNECTED`（保留任何真实 `destroy()` 失败错误），并自动删除沙箱 `singbox_runtime_config.json`；
   - 第三方应用核验升级为两步同会话双向增量校验（`beginExternalAppVerificationBaseline()` -> `evaluateExternalAppVerification()`），拒绝以历史累计流量或未确认预期出口的响应认定可用；
   - `PowerPolicyEngine.evaluateTrafficActivity()` 严格依据真实字节增量区分空闲长连接与活跃传输，并在熄屏尾随活跃期挂载唯一有界一次性冷却定时器（20.5s），冷却后自动从 `32 MiB` 降档至 `SCREEN_OFF_IDLE (28 MiB)` 且空闲期零定时器常驻。

4. **第二轮真机复测后的两大 P0 修复（`8df66b7` 之后）**：
   - **`ohos-go 19667c7` 网卡/地址查询 FD 与原生内存泄漏修复**：审核并加固 `third_party/patches/0001-ohos-go-19667c7-fix-net-ifaddrs-fd-leak.patch`（覆盖 `interfaceTable` / `interfaceAddrTable` 全部成功、异常残留 `errno`、`res == nil` 与 `Socket` 失败提前返回路径，配合空指针安全 `_C_freeifaddrs`），通过 `third_party/sing-box-lock.json` 锁定补丁与基线/目标文件 SHA-256；由 `scripts/prepare_ohos_go_overlay.py` 与 `scripts/build_libsingbox_ohos.sh` 自动在隔离工作目录生成 Go `-overlay`（绝不改动全局 SDK / 系统 Go，自动识别已打补丁的独立副本防止重复应用）；在 `scripts/verify_tlsdesc_elf.py` 强制校验动态符号表 `getifaddrs` ↔ `freeifaddrs` 成对导入（`--require-ifaddrs-fix`）并在二进制中注入 `ToolchainPatchID`；在 Go 引擎新增 `InterfaceQueryTracker` 脱敏统计 `interfaceRefreshCount` / `interfaceEnumCount` / `interfaceAddrQueryCount` / `interfaceRefreshSkipped` / `lastInterfaceCount` 并抑制离线与短窗重复刷新；
   - **修复多次独立切网触发 L1 → L2 → L3 错误逐级升级与跨重启流量相减**：重构 `GradedRecoveryExecutor`，将普通物理切网/离线复网与真实故障事件彻底分离（正常切网不再消耗 L1/L2/L3 故障额度）；将命令执行成功标记为 `AWAITING_VERIFICATION` 而非已解决，仅在收到同会话新鲜双向业务证据或端到端核验（拒绝零流量空闲、拒绝直连回退、拒绝 L3 `initializeProbeTunnel` 提前清空）后通过 `confirmBusinessRecovery()` 清零当次故障计数，同时保留跨事件滑动窗全局限频保护；`TrafficRateTracker`、`ConnectionDiagnostics`、`ConnectionController` 与 `LinkFlowVpnExtensionAbility` 全面按 `coreSessionId` 隔离计数纪元，禁止跨核心重启或 TUN 重建直接相减累计流量。

5. **第三轮真机复测后的 P0/P1 修复（`0c74c49` 之后）**：
   - **P0 连接资源与半关闭协程回收（`ConnectionRegistry`）**：第三轮真机测试证明 `ohos-go 19667c7` 补丁已使 FD 冷却基线收敛至 `41 → 46 → 44 → 46`、套接字收敛至 `3 → 7 → 7 → 7`，但暴露出切网后 `activeConnections`（`4 → 7 → 10`）与 `numGoroutine`（`19 → 22 → 25`）每轮各净增 3 的新问题。根因定位于 `sing-box v1.14.9` `ConnectionManager.CloseAll()` 仅关闭出站 OS 套接字，而当远端先发 FIN 触发 `finishConnectionCopy` -> `gTCPConn.CloseWrite()` 半关闭后，下载协程已退出，上传协程仍无超时阻塞于 `gTCPConn.WaitReadBuffer()`，因此离线/硬切网关闭出站套接字不会唤醒入站上传协程。现新增平台无关的 `ConnectionRegistry`（`core/linkflow-singbox/pkg/engine/connection_tracker.go`），在 `backend_singbox.go` 统一按 `stream`/`packet`/`flow` 三类追踪创建、关闭、存活时长、关闭原因与半关闭状态：离线/硬切网时按切换前序号 `CloseAllBefore(cutoffSeq, reason)` 与 `Stop()` 同步真实关闭旧入站句柄并安全唤醒读阻塞（`SoftResetOnly` 绝不断开健康长连接）；对无切网场景下的废弃半关闭 TCP 流设置 60s 仅在上传零字节时生效的 linger 回收（活跃半关闭上传自动续期）；并对外透传 `connectionLifecycle` 与 `startCount`/`stopCount`；
   - **P0 恢复机制三类时序修复**：重构 `GradedRecoveryExecutor` 将 `OFFLINE_PAUSED`、`RECOVERY_IN_FLIGHT`（含带 `operationId` 与 45s 有界超时的异步 L3 重建）与 `AWAITING_VERIFICATION` 严格分离——异步 L3 重建期间重叠断网/复网不再误升 L4，迟到/重复/错代/停服后 L3 回调自动忽略；`confirmBusinessRecovery()` 强制校验执行器实时在线状态（`this.networkAvailable`）、原始采样时间 `verifiedAtMs`（拒绝早于本次故障/恢复完成及上一故障复放证据）与 `episodeId`/`actionId`/`coreSessionId` 绑定，并修复扩展侧 `CONFIRM_BUSINESS_RECOVERY` 误用接收时刻 `Date.now()` 的问题；待验证期间反复物理切网不再消耗 L1→L4 预算；
   - **P1 保活与低功耗深化**：`PowerPolicyEngine.evaluateTrafficActivity()` 在熄屏态过滤 `<2 KiB` 微弱协议保活报文（解决第三轮 52B/156B TCP ACK 阻挡进入 `SCREEN_OFF_IDLE` 的问题），并将熄屏冷却收敛为有界指数退避（`20.5s → 60s → 180s` 后停止定时器，保护长连接传输同时消除周期性唤醒）；`SCREEN_OFF_IDLE` 日志刷盘延长至 60s 且入态一次性刷盘，`SCREEN_ON` 主动刷新快照；Go 核心引入 60s `FreeOSMemory` 冷却防抖（`freeOsDebouncedCount`）抑制快速开关屏 GC 抖动；`ConnectionNotificationService` 缓存 `WantAgent` 减少 IPC，且 UI `dispose()` 在独立 VPN 扩展仍存活时保留通知卡片并通知扩展进入后台态。

---

## 5. 验证状态边界（严守实事求是原则）

| 验证项 | 验证等级 | 具体说明 |
| --- | --- | --- |
| 阶段一修复与回归（`Sanitizer`、`VpnConfigRules`、`VpnStateReconciler`、`AppVisibilityClassifier`） | **自动化验证通过（Linux VM）** | `verify_stage1.py` + `tests/stage1/stage1_logic.test.mjs` 13/13（6 suites）通过 |
| 阶段二全部核心逻辑（含第三轮 P0 恢复时序回归与 P1 保活/低功耗回归） | **自动化验证通过（Linux VM）** | `verify_stage2.py` + `tests/stage2/stage2_core.test.mjs` 32/32（19 suites）通过 |
| 第三轮原始恢复时序复现脚本（未改动原文件） | **离线模拟回归通过（Linux VM）** | `node tests/stage2/2026-12-18-round3/recovery-timing-repro.mjs --check` 3/3 `PASS`（退出码 0），且 `unverified_fault_then_handoffs` 保持 `tiers: [1]`、`delayed_confirmation_while_offline.accepted === false` |
| Go 核心（含 `ConnectionRegistry` 固定负载对照、3 轮半关闭切网回归、12 轮切网压测、半关闭 linger、`SoftResetOnly` 保活、`FreeOSMemory` 防抖、`InterfaceQueryTracker`、`ManagedTunFd`、`FdBreakdown` 与 10 个 `LF_*` 导出） | **自动化验证通过（Linux VM）** | `go vet ./...`、`go test -count=1 -v -race ./...` 16/16 通过 + 带 `ToolchainPatchID` 的 `c-shared` 构建通过 |
| `ohos-go 19667c7` 补丁锁校验/隔离 Overlay（含真实 `19667c7` 上游文件端到端测试）+ ELF64 AArch64 `TLSDESC` / `freeifaddrs` 导入校验 + C++ NAPI 语法检查 | **自动化验证通过（Linux VM）** | `prepare_ohos_go_overlay.py --self-test` + `verify_tlsdesc_elf.py --self-test` + `g++ -std=c++17 -fsyntax-only -Wall -Wextra -Werror` 零告警通过 |
| `ohos-go v1.26.5-beta1`（19667c7 + 隔离 overlay）交叉编译完整 `sing-box v1.14.9` `-tags singbox` 生成 `libsingbox.so` | **待本地工作站验证** | 当前云端 VM 无 OpenHarmony NDK 与自举版 `ohos-go` 工具链 |
| DevEco Studio 26.0.0 Release 编译 ArkTS + `liblinkflow_napi.so` + 签名 HAP | **待本地工作站验证** | 需本地 HarmonyOS 7.0 (API 26) SDK 与本机调试签名 |
| HarmonyOS 7.0 第四轮真机复测（固定负载对照 + 3 轮/≥10 轮切网活动连接/协程/FD 收敛、恢复时序与正常切网零重启、熄屏降档与唤醒首请求、Dry-Run >65s、停服清理；通过后推进拔线 4 组 `2h–72h` 长测） | **待真机验证** | 严格按 [stage2-device-test-runbook.md](stage2-device-test-runbook.md) 第九章执行 |


