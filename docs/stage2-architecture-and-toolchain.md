# 阶段二架构说明、Toolchain 锁定与验证边界（Route A：`sing-box` + 内置 TUN）

> **选型确认**：项目负责人已确认阶段二最终采用 **路线 A（`sing-box` + 内置 `sing-tun`）**，全工程遵循 **GPL-3.0-or-later** 开源许可证。不再进行路线 A/B 选型反复。关于 ClashBox（[#158](https://github.com/xiaobaigroup/ClashBox/issues/158)）、FUNBOX 与 HarmonyOS 官方后台约束的完整对比分析，见 [clashbox-funbox-stability-research.md](clashbox-funbox-stability-research.md)。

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

## 2. 分层工程架构（ArkUI 解耦、零轮询跨进程事件与防回环）

```text
ArkUI Page (pages/Index.ets)              ← 仅订阅快照与触发交互；离屏 onPageHide 停表
   │
   ▼
ArkTS 核心管理层 (ets/core/)
   ├── ConnectionController.ets          ← 统一串行队列 enqueueOp + 五层联动恢复
   ├── ConnectionStateMachine.ets        ← 完整 7 状态机 + generation 围栏 + 拒绝伪造 CONNECTED
   ├── ProfileConfigManager.ets          ← 零默认凭据模板 + MTU 对齐 + TUN/DNS 防回环校验
   ├── ReconnectPolicy.ets               ← 事件驱动退避重连 + 断网挂起(零唤醒) + 回收重启
   ├── TrafficRateTracker.ets            ← 真实 TUN 增量计算实时 ↑↓ 速率与累计流量
   ├── ConnectionDiagnostics.ets         ← 五层诊断证据(宿主/VPN/sing-box/TUN/端到端)与假连接判定
   ├── EndToEndProbeService.ets          ← usingCache=false 授权目标真实 HTTP 验证（无直连回退）
   ├── NotificationCardFormatter.ets     ← 锁屏脱敏通知文案（状态/时长/速率/累计/动作）与离屏限流
   ├── ConnectionNotificationService.ets ← @kit.NotificationKit 状态卡片与断开/重连快捷动作
   ├── TelemetryMetrics.ets              ← 非计划断线/假连接/恢复耗时/FD/Heap/GC 长测指标
   └── NativeCoreAdapter.ets             ← 类型安全封装 liblinkflow_napi.so
   │
   ├── 跨进程控制面 (ets/common/ProbeBridge.ets)
   │    └── ui_runtime_command.json ──(Extension fileIo.createWatcher inotify 零轮询触发)──▶ Extension
   └── VPN 数据面扩展进程 (ets/vpn/LinkFlowVpnExtensionAbility.ets + cpp/ + linkflow-singbox/)
        ├── OH_NetConn_BindSocket (物理网卡 netId 缓存快速路径 + 切网立即失效)
        └── sing-box v1.14.9 (DNSRouter.ClearCache + ResetNetwork + /proc/net/dev + openFdCount)
```

---

## 3. 防回环、假连接防御、合规通知卡片与长测体系

1. **解决 ClashBox [#158](https://github.com/xiaobaigroup/ClashBox/issues/158) 故障链路（对比 [clashbox-funbox-stability-research.md](clashbox-funbox-stability-research.md)）**：
   - `protectProcessNet()` + C 回调同步 `OH_NetConn_BindSocket`（无 JS IPC 排队超时风险）；物理 `netId` 缓存在 `NotifyNetworkChange` 前立即失效并切回确认，保护失败硬终止拨号，禁止回环放行；
   - Go 核心新增 `Controller.opMu` 生命周期互斥锁，与 ArkTS `ConnectionController.enqueueOp` 形成双端串行；
   - `VpnConfig.mtu` 与 `sing-box` TUN `mtu` 在配置期与扩展启动期双重强制一致性校验（默认 `1400`，阻止 `ERR_MTU_MISMATCH`）。
2. **五层防假连接与低功耗机制**：
   - 严格区分 **宿主存活 / VPN 存活 / 核心存活 / TUN 数据增量 / 端到端真实可用**：仅凭 VPN 图标、进程存在或 `tunFd >= 0` 时至多判定为 `TUN_ACTIVE_E2E_UNVERIFIED`，不冒充已验证可用；
   - 空闲无业务请求保持 `IDLE_UNKNOWN`，不发送定期心跳/探测维持假象；仅响应系统 `NetConnection` 变化、有活跃请求时的 `DEGRADED` 无回包特征或用户/亮屏有界探测结果；发现假连接先触发 `RESET_NETWORK` + `DNSRouter.ClearCache()`，必要时按有界退避恢复，绝不回退直连。
3. **合规通知栏状态卡片（对照 [stability-acceptance.md](stability-acceptance.md)）**：
   - 经 `@kit.NotificationKit` `SlotType.SERVICE_INFORMATION` 展示：**当前状态与健康标识、连接时长、实时上下行速率、累计流量、快捷 `断开` 与 `重连` 按钮**；
   - 严禁虚假 `DATA_TRANSFER` 进度、后台定位、静音播放或 PiP 保活；锁屏期间禁止周期刷屏；权限受限时降级保留应用内控制。
4. **长测与 ClashBox 同机对照标准（`2h / 8h / 24h / 48h / 72h`）**：
   - 15 分钟锁屏测试明确降级为“基础功能烟测”，不代表长稳通过；正式验收按 [device_evidence_template.json](../tests/stage2/device_evidence_template.json) 覆盖 **2、8、24、48、72 小时** 且分别测量 **完全空闲**（严禁定时请求人为维持）与 **持续实际使用**，同条件对比 ClashBox 断流次数、恢复耗时、电量消耗、内存、CPU 与温升。

---

## 4. 已验证 vs 待真机验证清单（严守实事求是边界）

| 项目 | 当前环境验证状态 | 具体说明 |
| --- | --- | --- |
| 阶段一修复与架构逻辑 (`Sanitizer`、`VpnConfigRules`、`VpnStateReconciler`、`AppVisibilityClassifier`) | **已在 Linux VM 通过** | `verify_stage1.py` 通过；`tests/stage1/stage1_logic.test.mjs` 全部通过 |
| 阶段二状态机、MTU 一致性、五层防假连接、实时速率、通知文案与重连策略 | **已在 Linux VM 通过** | `tests/stage2/stage2_core.test.mjs` 与 `verify_stage2.py` 全部通过 |
| Go 核心控制器、`/proc/net/dev` 解析、`openFdCount`、保护器硬中止与 `cgo` 导出 | **已在 Linux VM 通过** | `go vet ./...`、`go test -v -race ./...` 及 `cgo -buildmode=c-shared` 导出 10 个 `LF_*` 符号通过 |
| ELF64 AArch64 `TLSDESC` / `R_AARCH64_TLS_TPREL64` 拦截逻辑 | **已在 Linux VM 自测通过** | `python3 scripts/verify_tlsdesc_elf.py --self-test` 通过 |
| C++ NAPI 与物理网卡缓存保护语法检查（Mock OHOS 头文件） | **已在 Linux VM 通过** | `g++ -std=c++17 -fsyntax-only -Wall -Wextra -Werror` 零告警通过 |
| 使用 `ohos-go` 交叉编译完整 `sing-box v1.14.9` `-tags singbox` 生成 `libsingbox.so` | **待本地工作站验证** | 当前云端 VM 无 OpenHarmony NDK 与自举版 `ohos-go` 工具链 |
| DevEco Studio 26.0.0 Release 编译 `linkflow_napi` CMake 与完整 signed HAP | **待本地工作站验证** | 需本地 HarmonyOS 7.0 (API 26) SDK 与本机调试签名 |
| HarmonyOS 7.0.0.115 真机 `T1–T8` 及 `2h / 8h / 24h / 48h / 72h` + ClashBox 对照 | **待真机验证** | 严格按 [stage2-device-test-runbook.md](stage2-device-test-runbook.md) 执行 |
