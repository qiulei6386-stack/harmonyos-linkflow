# 阶段二架构说明、Toolchain 锁定与验证边界（Route A：`sing-box` + 内置 TUN）

> **选型确认**：项目负责人已确认阶段二最终采用 **路线 A（`sing-box` + 内置 `sing-tun`）**，全工程遵循 **GPL-3.0-or-later** 开源许可证。不再进行路线 A/B 选型反复。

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

## 2. 分层工程架构（ArkUI 解耦、真实 TUN fd 接入与防回环）

```text
ArkUI Page (pages/Index.ets)              ← 仅订阅快照与触发交互；离屏 onPageHide 停止轮询
   │
   ▼
ArkTS 核心管理层 (ets/core/)
   ├── ConnectionController.ets          ← 协调会话、网络切换恢复、锁屏与省电配额
   ├── ConnectionStateMachine.ets        ← 完整 7 状态机 + generation 单调围栏 + 拒绝伪造 CONNECTED
   ├── ProfileConfigManager.ets          ← 零默认凭据模板 + TUN/DNS 防回环配置构建与校验
   ├── ReconnectPolicy.ets               ← 事件驱动退避重连 + 断网挂起(零唤醒) + 回收重启
   ├── ConnectionDiagnostics.ets         ← 五层诊断证据(宿主/VPN/sing-box/TUN/端到端)与限频探测器
   ├── NotificationCardFormatter.ets     ← 锁屏脱敏通知文案与离屏刷新节流规则（Node 22 可单测）
   ├── ConnectionNotificationService.ets ← @kit.NotificationKit 状态卡片与断开/重连快捷动作
   ├── TelemetryMetrics.ets              ← 阶段 3/6 低功耗与 24h 稳定性可测指标预留
   └── NativeCoreAdapter.ets             ← 类型安全封装 liblinkflow_napi.so
```

---

## 3. 防回环、DNS、断流分层与通知栏控制

1. **防流量回环三保险**：
   - `VpnExtensionAbility` 内调用 `vpnConnection.protectProcessNet()`（已在阶段一真机验证成功）；
   - `libsingbox.so` 加载时自动通过 `LF_RegisterProtector(LinkFlowProtectSocketCallback)` 注册 C 回调，Go `adapter.PlatformInterface.AutoDetectInterfaceControl(fd)` 对每个出站拨号 Socket 调用 `OH_NetConn_BindSocket` 显式绑定到经核验且非 `NETCONN_BEARER_VPN` 的物理网络（以太网 / Wi-Fi / 蜂窝）；
   - 分流黑名单模式下默认追加本应用包名（按应用分流保护）。
2. **DNS 防回环与根证书**：
   - 引导 DNS (`dns-bootstrap`, `udp/223.5.5.5`, `detour: "direct"`) 解析加密 DNS 服务器域名；
   - `route.rules` 首条强制声明 `{"protocol":"dns","action":"hijack-dns"}` 且 `tun.auto_route = false`；
   - `certificate.store = "mozilla"` 内嵌 Mozilla 根证书。
3. **五层连接诊断与事件驱动恢复（对齐 [stability-acceptance.md](stability-acceptance.md)）**：
   - 将状态严格拆分为 **宿主应用 / VPN 服务 / `sing-box` / TUN 转发增量 / 端到端真实请求** 五层独立证据：空闲无请求时 `TUN = IDLE_UNKNOWN`，**不因静态计数零增量误判断流**，也**不允许用直连回退掩盖隧道故障**。
   - `NetConnection` 监听到 `netLost` / `netUnavailable` 时，`ReconnectPolicy` **立即取消重试与定时器并进入离线挂起**（零轮询唤醒耗电）；切网时由 `LF_NotifyNetworkChange` 触发 `sing-box` `ResetNetwork()` + `ClearDNSCache()`。
4. **通知栏连接卡片与合规边界（参考 ClashBox / FUNBOX 对照原则）**：
   - 借鉴独立进程职责解耦思路与常规通知控制入口，使用 `notificationManager`（`SERVICE_INFORMATION` 渠道 + `wantAgent` `断开`/`重连` 动作按钮），离屏期间禁止刷屏通知；权限受限时降级保留应用内控制。
   - **严禁违规保活**：不申报无效/虚假 `DATA_TRANSFER` 长时任务，不使用仅系统代理可创建的第三方受限 `systemLiveView`，不播放静音音频或假定位，锁屏与通知正文严格经 `Sanitizer` 脱敏。
5. **阶段三可测量指标预留**（[TelemetryMetrics.ets](../app/entry/src/main/ets/core/TelemetryMetrics.ets) + [device_evidence_template.json](../tests/stage2/device_evidence_template.json)）：
   - 累计连接时长、单次连续运行时长、断线次数与原因直方图、恢复耗时、人工干预次数、QoS/OS 回收次数、Go Heap / GC / Goroutine 数、电量温度与 ClashBox 同设备对照记录槽位。

---

## 4. 已验证 vs 待真机验证清单（严守实事求是边界）

| 项目 | 当前环境验证状态 | 具体说明 |
| --- | --- | --- |
| 阶段一修复与架构逻辑 (`Sanitizer`、`VpnConfigRules`、`VpnStateReconciler`、`AppVisibilityClassifier`) | **已在 Linux VM 通过** | `verify_stage1.py` 通过；`tests/stage1/stage1_logic.test.mjs` 通过 |
| 阶段二核心状态机、配置构建、重连策略、遥测 (`ConnectionStateMachine`、`ProfileConfigManager`、`ReconnectPolicy`、`TelemetryMetrics`) | **已在 Linux VM 通过** | `tests/stage2/stage2_core.test.mjs` 全部通过；`verify_stage2.py` 通过 |
| Go `linkflow-singbox` 控制器、配置防回环校验、`cgo` C-ABI 符号导出 (`!singbox` 宿主机构建) | **已在 Linux VM 通过** | `go vet ./...`、`go test -v -race ./...` 及 Linux `cgo -buildmode=c-shared` 导出全部 10 个 `LF_*` 符号通过 |
| ELF64 AArch64 `TLSDESC` / `R_AARCH64_TLS_TPREL64` 拦截逻辑 | **已在 Linux VM 自测通过** | `python3 scripts/verify_tlsdesc_elf.py --self-test` 通过 |
| C++ NAPI 源码严格编译语法检查（配合 `/tmp` 临时 Mock OHOS 头文件） | **已在 Linux VM 通过** | `g++ -std=c++17 -fsyntax-only -Wall -Wextra -Werror` 零告警通过 |
| 使用 `ohos-go` 交叉编译完整 `sing-box v1.14.9` `-tags singbox` 生成 `libsingbox.so` | **待本地工作站验证** | 当前云端 VM 无 OpenHarmony NDK 与自举版 `ohos-go` 工具链 |
| DevEco Studio 26.0.0 Release 编译 `linkflow_napi` CMake 与完整 signed HAP | **待本地工作站验证** | 需本地 HarmonyOS 7.0 (API 26) SDK 与本机调试签名 |
| HarmonyOS 7.0.0.115 真机回归修复 + `libsingbox.so` `dlopen` + 真实 TUN fd 数据面穿透、网络切换、锁屏功耗 | **待真机验证** | 严格按 [stage2-device-test-runbook.md](stage2-device-test-runbook.md) 执行 |
