# ClashBox（#158）、FUNBOX 与 HarmonyOS 官方后台机制对比调研

> **调研原则与证据边界**：本文所有分析严格基于公开可验证源码（[xiaobaigroup/ClashBox](https://github.com/xiaobaigroup/ClashBox) `master` 分支 `1fdc47eb` / Release `1.7.4`）、[ClashBox Issue #158](https://github.com/xiaobaigroup/ClashBox/issues/158) 及 OpenHarmony 官方文档（`continuous-task.md`、`net-vpnExtension.md`、`js-apis-resourceschedule-backgroundTaskManager.md`）。对尚未查到公开源码或可验证技术文档的对象（如 FUNBOX 通知卡片内部与后台任务的真实绑定方式）明确标注为 **未确认**，不作猜测。

---

## 一、ClashBox 架构分析与 Issue #158 七条断流故障链路

### 1.1 开源项目架构概览

| 维度 | ClashBox 实现机制（`master` `1fdc47eb`） | 对 LinkFlow 阶段二的工程启发 |
| --- | --- | --- |
| **仓库与许可** | `xiaobaigroup/ClashBox`，`GPL-3.0`，Release `1.7.4` | 与 LinkFlow 路线 A（`sing-box` + `GPL-3.0-or-later`）兼容 |
| **双进程模型** | UI 主进程 `EntryAbility`（持有 `ClashViewModel`）+ 独立 VPN 扩展进程 `ClashVpnAbility`（`VpnExtensionAbility`，`"type": "vpn"`，持有 `SocketStubService`、`FlClashVpnService`、`libflclash.so`） | 坚持主界面与 `VpnExtensionAbility` 双进程职责分离，避免 UI 回收拖垮隧道 |
| **跨进程 IPC** | Local Unix Socket（`ClashBox.sock` / `clash_go.sock`）+ 文本锁文件 `vpn_ipc.lock` | 原生 Go C-ABI 在 `VpnExtensionAbility` 进程内直接 `dlopen`，控制面改用单写入者原子状态 + `fileIo.createWatcher` 事件通知，消除 Socket 分包/合包与句柄泄露 |
| **配置与参数传递** | `vpnConfig` 与内核分别维护 `tun-ip` / `mtu` / `routeAddress` | 必须前后端参数一致性校验（尤其是 MTU 必须统一为 `1400`） |

### 1.2 ClashBox Issue #158 确认的七条故障链路与 LinkFlow 根治方案

[ClashBox Issue #158](https://github.com/xiaobaigroup/ClashBox/issues/158) 在真机条件（HUAWEI Mate 60 Pro `ALN-AL80`、HarmonyOS 7.0.0 API 26、`vpn-tun` `172.19.0.1`、MTU `1400`、代理端口 `7890`）下记录了典型**“假连接”**现象：系统状态栏 VPN 钥匙图标与进程仍在，`vpn-tun` 与 `7890` 端口仍在，但新增请求全部卡住，`vpn-tun` 计数停止增长。该 Issue 确认了七条关键故障链路：

| # | ClashBox #158 故障链路 | LinkFlow 阶段二针对性架构解决方案 |
| --- | --- | --- |
| **1** | **本地 IPC 消息边界与 FD 累积**：`clash_go.sock` 基于 `"EOF"` 分帧易拆包/粘包，普通 RPC 与长连接关闭不全导致文件描述符（FD）持续增长并阻塞新连接 | Extension 进程内直接经 C++ NAPI -> C-ABI 函数调用 `libsingbox.so`（无本地 IPC Socket 分帧风险）；Go 侧上报 `openFdCount` (`MetricsSnapshot`) 供 48h/72h 回归监控 FD 趋势 |
| **2** | **异步 TUN 启停假成功与时序竞态**：`startVpn()` 先返回 `tunFd > -1`，异步起核心失败后仍可能残留假状态；`stopTun()` 在 goroutine 内异步关闭，快速重启时误关新隧道 | 引入 Go `Controller.opMu` 生命周期互斥锁，确保 `Stop()` 完整销毁与释放后再允许新 `Start()`；ArkTS `ConnectionStateMachine` 强制 `tunFd >= 0 && coreRunning && dataPlaneVerified` 才可入 `CONNECTED`，启动核心失败立即 fail-closed 回收 TUN fd |
| **3** | **出口 `protect` 走异步 JS IPC 易超时回环**：Go 每次拨号阻塞等 Unix Socket 发回 JS 执行 `vpnConnection.protect(fd)` 再写回 `setFdMap(fd.id)`；后台 JS 线程受限时超时或失败，触发**流量回环 + 全网/DNS 中断** | 采用双重纯原生保护：`VpnConnection.protectProcessNet()`（进程级）+ C++ [`LinkFlowProtectSocketCallback`](file:///home/antigravity/qiulei6386-stack/harmonyos-linkflow/app/entry/src/main/cpp/net_protector.cpp) 直接在 Go 拨号协程内同步调用 `OH_NetConn_BindSocket`（零 JS 线程排队；`NotifyNetworkChange` 时立即失效并刷新物理网卡缓存，保护失败直接硬中断该次拨号，严禁未保护放行回环） |
| **4** | **VPN 启停缺少统一串行队列**：UI、系统回调与重连逻辑交叉并发，依赖固定延时（`500ms`/`600ms`） | [`ConnectionController`](file:///home/antigravity/qiulei6386-stack/harmonyos-linkflow/app/entry/src/main/ets/core/ConnectionController.ets) 建立统一串行操作队列 `enqueueOp`，结合 [`VpnStateReconciler`](file:///home/antigravity/qiulei6386-stack/harmonyos-linkflow/app/entry/src/main/ets/common/VpnStateReconciler.ets) 代数围栏与系统 `connection.getAllNets()` 权威核验，禁止固定延时伪造状态 |
| **5** | **后台定时器在异常路径泄漏**：`LiveViewUtil.ets` 在发起 `startLiveView()` 前就创建 1s `setInterval`，异常中断后孤立定时器持续消耗 CPU/电量 | LinkFlow 完全避免锁屏/离屏高频定时器；`Index` `onPageHide()` 立即停表，`VpnExtensionAbility` 进程内通过内核 `fileIo.createWatcher`（事件驱动 inotify）响应状态查询与策略下发，零后台周期唤醒 |
| **6** | **TUN MTU 与系统网卡不一致**：`CommonVpnService.ets` 设为 `1400`，而 `proxy_core/src/flclash/tun/tun.go` 硬编码 `MTU: 9000`，放大分片丢包与 TX 错误 | 默认统一 `1400`，并通过 [`ProfileConfigManager.validateMtuAlignment`](file:///home/antigravity/qiulei6386-stack/harmonyos-linkflow/app/entry/src/main/ets/core/ProfileConfigManager.ets) 在启动前强校验 `VpnConfig.mtu` 与 `sing-box` TUN inbound `mtu` 严格一致 |
| **7** | **多用户/隐私空间同包冲突与固定端口占用**：普通空间与隐私空间竞争系统 VPN 及固定 `7890` 端口 | LinkFlow 阶段二采用纯 `sing-tun` 接入系统分配 `tunFd`，默认不监听固定混合代理端口；遇到 `2203002`（系统已存在活跃 VPN）严格保留真实错误码并提示用户先停用冲突实例 |

---

## 二、HarmonyOS 官方后台运行机制核查与 ClashBox / FUNBOX 合规边界

### 2.1 HarmonyOS Stage 模型官方约束（`openharmony/docs`）

1. **`VpnExtensionAbility` 与长时任务的关系**（[continuous-task.md](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/continuous-task/)、[net-vpnExtension.md](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/net-vpnextension/)）：
   - Stage 模型中，`backgroundTaskManager.startBackgroundRunning` **仅支持 `UIAbility` 申请**，不支持 `VpnExtensionAbility` 自行申请。
   - 系统并未提供名为 `"vpn"` 的长时任务类型，官方后台模式包括 `dataTransfer`、`audioPlayback`、`audioRecording`、`location`、`bluetoothInteraction`、`multiDeviceConnection`、`wifiInteraction`、`voip`、`taskKeeping`（仅部分大屏/2in1）等。
   - 对 `DATA_TRANSFER`（数据传输）类型，系统存在**一致性核查**：未托管实际传输行为（或持续速率低于阈值、或首次实况窗进度更新超过 10 分钟、或借 `DATA_TRANSFER` 维持心跳/长连接）会触发系统挂起或终止；一旦任务结束未及时取消也会被管控。
2. **ClashBox 工程内的可选后台保活方式审查（LinkFlow 明确禁用项）**：
   - ClashBox `module.json5` 声明了 `"dataTransfer"`、`"location"`、`"taskKeeping"` 及高精度/后台定位权限，在 `Backgrounder.ets` 中提供了“模拟下载（伪造 `99.9%` `downloadTemplate`）”、“模拟定位（后台低功耗 GPS 监听）”、“模拟画中画（PiP）”等可选方式，并在 `LiveViewUtil.ets` 申请 `"QUEUE"` 实况窗。
   - **LinkFlow 严格不采纳任何上述变通或违规保活手段**（严禁虚假 `DATA_TRANSFER` 进度、后台定位权限与定位伪造、静音音频、`Pip`、非适用场景的 `SYSTEM_LIVE_VIEW`）。LinkFlow 的长期在线能力必须建立在：**官方 `VpnExtensionAbility` 数据面进程职责纯净 + 极低内存/Wakeup 开销 + `NetConnection` 系统网络事件驱动 + `ServiceReclaimed` 受限有界自动恢复 + 全链防回环**之上。

### 2.2 FUNBOX 参考调研边界与通知卡片合规设计

- **FUNBOX 公开核查结论**：经检索公开 GitHub/Gitee 与网络公开技术资料，截至当前 **未找到 FUNBOX 在 HarmonyOS NEXT / 7.0 下的开源仓库或公开架构文档**；其通知栏状态卡片究竟绑定系统长时任务、`LiveViewKit` 还是常规 `NotificationKit` 卡片，现阶段标记为 **未确认**（按 [stability-acceptance.md](file:///home/antigravity/qiulei6386-stack/harmonyos-linkflow/docs/stability-acceptance.md) 纪律，仅保留真机可观察功能清单，不臆测未公开实现）。
- **LinkFlow 合规通知卡片方案**（[ConnectionNotificationService.ets](file:///home/antigravity/qiulei6386-stack/harmonyos-linkflow/app/entry/src/main/ets/core/ConnectionNotificationService.ets) + [NotificationCardFormatter.ets](file:///home/antigravity/qiulei6386-stack/harmonyos-linkflow/app/entry/src/main/ets/core/NotificationCardFormatter.ets)）：
  - 使用系统标准 `@kit.NotificationKit`（`SlotType.SERVICE_INFORMATION` + `NOTIFICATION_CONTENT_BASIC_TEXT`），通知仅负责状态展示与控制：
    1. 当前连接状态（已连接 / 连接中 / 重试中 / 疑似假连接 / 连接失败）与端到端校验简要标识；
    2. 本次会话连接持续时间（`HH:MM:SS`）；
    3. 实时上/下行速度（`↑.../s ↓.../s`，由真实 TUN / `sing-box` 字节增量计算）；
    4. 累计上/下行流量（`累计 ↑... ↓...`）；
    5. 通过 `wantAgent` 绑定主卡片“点击回到应用”及动作按钮 **`断开`**、**`重连`**。
  - **零虚报与省电规则**：断开后立即 `cancel()` 清理；亮屏刷新受最小冷却时间限制，**锁屏熄屏期间禁止周期刷新通知正文**；通知权限关闭时自动降级，保持应用内完整控制权。

---

## 三、五层诊断与低功耗假连接防御架构

为解决 ClashBox `#158` 所暴露的“图标存在、进程存在、TUN 存在但实际不能上网”问题，LinkFlow 阶段二强制拆分 **五层独立证据**（[ConnectionDiagnostics.ets](file:///home/antigravity/qiulei6386-stack/harmonyos-linkflow/app/entry/src/main/ets/core/ConnectionDiagnostics.ets)）：

| 层次 | 采集来源 | 单独能证明什么 | **绝对不能单独证明什么** |
| --- | --- | --- | --- |
| **1. 宿主应用层** | `EntryAbility` / `ConnectionController` | 主界面存活与前后台迁移记录 | VPN 隧道或内核仍在工作 |
| **2. VPN 服务层** | `LinkFlowVpnExtensionAbility` + OS `getAllNets(BEARER_VPN)` | 扩展存活、授权有效、`tunFd >= 0`、路由下发 | 核心是否就绪、是否发生回环 |
| **3. `sing-box` 核心层** | `libsingbox.so` `LF_GetMetricsJSON()` | 核心活跃、保护成功/失败计数、Heap、Goroutine、FD 数 | 外部网络可达性 |
| **4. TUN 数据转发层** | `/proc/net/dev` (`vpn-tun`) + `sing-box` `ConnectionTracker` 增量 | 有业务时 `rxDelta/txDelta` 增长与丢包/错误计数 | 无业务请求时计数静止 **=`IDLE_UNKNOWN`（不可误判断流）** |
| **5. 端到端验证层** | [`EndToEndProbeService`](file:///home/antigravity/qiulei6386-stack/harmonyos-linkflow/app/entry/src/main/ets/core/EndToEndProbeService.ets) (`usingCache: false`，无直连回退) | 用户授权目标真实 HTTP 响应与耗时、区分 `DNS_ERROR` / `TUNNEL_FAILURE` / `TARGET_ERROR` / `OFFLINE_PHYSICAL` | — |

**防假连接与低功耗触发准则**：
1. 隧道刚建立但未经过端到端核验时，健康结论严格为 `CORE_READY`（`TUN_ACTIVE_E2E_UNVERIFIED`），而非直接判定端到端畅通；若探测进程受 `protectProcessNet()` 或分流旁路影响导致 TUN 字节增量为 0，强制降级为 `CHANNEL_BYPASSED`。
2. 长时间完全空闲测试期间，**严禁定时发送主动探测或心跳包“人为维持连接”**（`RateLimitedProbeGate` 在熄屏及断网态默认禁止主动探测）；仅监听 OS `NetConnection` 事件、核心返回错误或用户在亮屏期间主动验证请求。
3. 出现**有活跃请求但收包零增长（`DEGRADED`）**或**底层在线但端到端表现为 `TUNNEL_FAILURE` / `DNS_ERROR`**，即判定 `CONFIRMED_STALLED`（`SUSPECTED_FAKE_CONNECTION`）并按四级分级恢复顺序执行（`L1` 软重置出站/DNS -> `L2` 复用现有 `tunFd` 热重启核心 -> `L3` 有界重建 TUN（最多 1 次）-> `L4` 提示用户干预），**严禁自动回退直连掩盖故障**。

---

## 四、补充对标：`singbox_harmony`、`TunBox` 与华为官方企业 VPN 保活架构

结合 [stage2-background-stability-and-power.md](stage2-background-stability-and-power.md) 的专项复核，本轮进一步对比了以下三份公开一手资料，并将合规可落地的工程实践吸收至阶段二源码：

| 参考来源 | 关键设计要点 | LinkFlow 吸收落地与差异化边界 |
| --- | --- | --- |
| **[bigbearcool/singbox_harmony](https://github.com/bigbearcool/singbox_harmony)** | `SingboxVpnAbility.ets` 在扩展进程内持有 `HandoverDebouncer` 合并切网抖动、通过 `physicalNetwork()` 排除 `BEARER_VPN`、用 `ui-demand.json` 按需门控前台指标刷新、对状态推送做去重节流 | LinkFlow 已在 [`LinkFlowVpnExtensionAbility.ets`](../app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets) 内落地物理网卡优先选择（排除 `BEARER_VPN`）、[`NetworkEventCoalescer.ets`](../app/entry/src/main/ets/core/NetworkEventCoalescer.ets) 去重合并（区分 `SOFT_DNS_ROUTE` 与 `HARD_SWITCH`）以及前台按需 `SYNC_METRICS` 门控；但避免直接照搬固定防抖延时掩盖竞态，坚持双端事件语义合并与串行执行 |
| **[xiaoli8571/TunBox](https://github.com/xiaoli8571/TunBox)** | `VpnRecoveryPolicy.ets` 将恢复划分为 `CORE_RECOVERY` -> `TUN_REBUILD` -> `LEAK_BLOCKED`，区分不可重试启动错误（如配置错误、`2203002` 冲突）并支持健康后重置计数 | LinkFlow 实现独立可测试的 [`GradedRecoveryExecutor.ets`](../app/entry/src/main/ets/core/GradedRecoveryExecutor.ets)，进一步拆细为 4 级（`L1` 出站软重置 -> `L2` 复用 `tunFd` 重启核心 -> `L3` 有界重建 TUN -> `L4` 人工操作），支持断网暂停零拨号、复网单次自动恢复及 `errorStamp` 幂等防消耗 |
| **[华为官方架构指南：企业办公类应用 VPN 保活](https://developer.huawei.com/consumer/cn/doc/architecture-guides/officenetwork-0000002795541942/)** | ① 独立 `VpnExtensionAbility` 进程承载隧道；② 应用内私密 `CommonEvent`（设置 `bundleName` 与 `publisherBundleName`）推送状态变化；③ 宿主从后台/冻结恢复时重新订阅并核对快照；④ 45 秒连接超时 watchdog 避免永久卡在连接中；⑤ 处理无参 `Want` 拉起恢复 | LinkFlow 通过 [`VpnEventProtocol.ets`](../app/entry/src/main/ets/common/VpnEventProtocol.ets) 落地带 `epoch` 隔离的应用内 `CommonEvent` 推送、前台自动重订阅与 45s 连接 watchdog；同时在 `onCreate()` 中加入 **STOP 意图守卫**（防止用户手动停止后被无参 `Want` 误复活）。鉴于华为不同官方页面对宿主退出后 `VpnExtensionAbility` 存活期的描述存在差异，所有 6 项生命周期场景均以 HarmonyOS 7.0 真机实测为准，**不承诺未经实测的“永久保活”** |

