# 兼容容器（出境易 / 卓易通）与来源诊断真机验收方案

2026 年 12 月 19 日已完成两款宿主的单应用白名单实测，详见[真机记录及脱敏数据](../tests/stage2/2026-12-19-host-routing/README.md)。两组均观测到代理回传，尚未验证每个子应用的出口。下文的多应用对照、协议覆盖和来源诊断仍待分项验证。

## 一、前提与安全红线

1. 不得在未获得官方资料或授权真机核实前，将第三方线索 `com.easy.hmos.abroad`（出境易）或 `com.droi.tong`（卓易通）直接写入 `VpnConfig.trustedApplications`。
2. 禁止提交或上传真实节点、订阅地址、签名配置、证书、私钥、设备标识、UID 原值、IP 地址、端口、域名访问明细、已安装应用清单或原始流量日志。
3. 来源诊断原型（`connection_owner_diag.go` / `OwnerUidDiagnosticGuard.ets`）默认关闭，仅记录会话内匿名计数（`same` / `different` / `unknown`），严禁将 UID 直接视为 `bundleName` 或用于自动绑定应用路由。

## 二、待 DevEco Studio 26 SDK 核实项

1. **API 21+ `querySchemes` 上限**：当前代码保守保持 `50`（已声明 `49` 项）；请在本地 DevEco Studio 26 SDK 文档与编译检查中核实 `API21_PLUS_DOC_QUERY_SCHEMES_LIMIT = 200` 是否生效。
2. **API 23+ `NetworkKit.connection.getConnectOwnerUid` 签名**：核实同步/异步参数、返回类型、权限需求（当前工程已声明 `ohos.permission.GET_NETWORK_INFO`）及失败错误码。
3. **无签名 API 26 编译**：在本机使用 DevEco Studio 26.0.0 Release 核验 `HarmonyNativeAppProbeCatalog.ets`、`HarmonyAppVisibilityService.ets`、`ContainerHostPreset.ets`、`AppVisibilityRefreshCoordinator.ets`、`OwnerUidDiagnosticGuard.ets`、`SplitTunnelTabView.ets` 与 `Index.ets` 的严格 ArkTS 编译通过。
4. **容器宿主真实身份**：仅在授权测试机上核实出境易、卓易通的真实 HarmonyOS `bundleName` 及兼容模式行为；若内部子应用使用其他独立身份，必须如实记录「无法保证全覆盖」。

## 三、三应用同目标对照矩阵（仅宿主 vs 未选宿主）

准备两个兼容容器内部应用（记作 **C1**、**C2**）和一个未被选中的原生浏览器（记作 **B0**），均访问同一个可控测试目标（如同一受控 HTTPS 页面或非缓存探针，禁止直连回退掩盖故障）。

| 组别 | VPN 范围 | 模式 | 观测对象 | 预期入口（是否进 TUN） | 预期出口（节点 / 直连） | 备注 |
| --- | --- | --- | --- | --- | --- | --- |
| A | 仅容器宿主（已核实） | 全部走所选节点 (`host_all_to_node`) | C1、C2 | 若与宿主同身份则进入 | 所选节点出口 | 节点失效时不得静默直连 |
| A | 仅容器宿主（已核实） | 全部走所选节点 (`host_all_to_node`) | B0（未选原生浏览器） | **不得进入** | 原物理网络直连 | 验证不影响其他普通应用 |
| B | 仅容器宿主（已核实） | 按服务智能分流 (`smart_by_service`) | Google 搜索 / 翻译 / 相册 | 进入（同身份前提下） | 搜索走节点 A、翻译走节点 B、国内直连 | 仅域名命中不能反推来自哪款具体 App |
| C | 未选容器宿主（如仅选 B0） | 任意 | C1、C2 | **不得进入** | 原物理网络直连 | 反向对照，确认隔离生效 |
| D | 混合列表（宿主 + 浏览器） | 尝试 `host_all_to_node` | — | **拒绝启用** | 保持原配置 | 禁止把浏览器强制全局代理 |

## 四、协议与缺口核查清单

1. **DNS**：确认 `dns-remote` / 专用节点 DNS 与 `route.rules` 同序（`translate.google.com`、`photos.google.com` 不被 `google.com` 抢占，`translate.googleapis.com` 不被 `googleapis.com` 抢占）。
2. **TCP**：确认容器内受控新流的双向字节增量与目标出口一致。
3. **UDP**：确认 QUIC / HTTP/3 或普通 UDP 未被静默直连绕过；同时确认来源诊断遇到 UDP 弱匹配时只计入 `skippedUdpWeakMatch` / `unknown`，不自动绑定。
4. **IPv6**：记录开启/关闭 `acceptIpv6` 两种配置下是否出现直连 IPv6 泄漏缺口；未开启时必须保留风险提示。
5. **局域网例外**：确认 `ip_is_private` 与本地后缀保留直连，且不破坏节点失败不直连的公网策略。

## 五、重启、失败与回滚核验

1. **断开态展示**：断开后容器状态区域仅允许显示「已配置」，不得残留实时命中或响应正常状态。
2. **取消 / 失败 / 空名单 / 身份过期 / 回执不符**：逐项模拟，确认恢复到切换前**完全相同**的范围、节点与单独设置，绝不退化为 `ALL_APPS`。
3. **重启 LinkFlow 与重启手机**：冷启动和回前台后验证异步分批刷新不阻塞 UI、不轮询后台、不把历史 `verifiedIdentityOverrides` 冒充为最新探测证据；确认 `query_failed` 与 `not_found` 仍分开显示。
4. **节点切换规则顺序**：测试搜索→A & 翻译→B，以及反向搜索→B & 翻译→A，验证预览、DNS 与路由配置完全同序。

## 六、来源诊断匿名计数核验（默认关闭，仅受控启用）

1. 默认构建确认 `OwnerUidDiagSnapshot.enabled === false`、`skippedDisabled` 递增且 `lookupFn` 零调用。
2. 受控短时启用后，仅对比两款容器内应用（C1、C2）与未选浏览器（B0）在 **TCP** 受控新流上的匿名计数：
   - 记录 `same`、`different`、`unknown`、`skippedUdpWeakMatch`、`skippedRateLimited`、`timedOut`、`invalidUid`、`droppedQueueFull`、`queryErrors`。
   - 核验导出的 JSON 中不含任何 UID 原值、IP、端口或域名。
   - 若 C1/C2 出现 `different` 或大量 `unknown`，说明容器内部存在跨身份子进程或弱匹配，必须继续保持「无法保证全覆盖」提示，不得自动绑定。

## 七、P0 状态修复复测与 P2 同机对照验收方案

> **如实说明**：2026 年 12 月 19 日单宿主真机实测仅验证了出境易与卓易通手动白名单分流与代理回传（其中卓易通安装阶段有 1 次直连选择且返回 0 B，尚无法确认其目标身份），**未进行切网、长时间锁屏或拔线耗电测试**，因此本轮**不宣称**任何实测续航或耗电改善，所有功耗结论须按下述对照方案真机复测后得出。

### 7.1 P0 状态一致性与清理复测矩阵

1. **后台返回同会话核对（修复「正在核对系统」卡住）**：
   - 仅选卓易通或出境易建立真实连接，切入目标宿主使用 30 秒以上再切回 LinkFlow。
   - 核验：首页在首次系统查询与扩展 `SYNC_METRICS` 心跳**任意返回顺序**下均迅速恢复 `已连接`，不陷入无限转圈；分流页宿主卡片同步显示 `重连后已应用`、`未核实安装 / 检测到入口`、`流量覆盖未验证` 三项独立状态，通知卡片与计时一致。
   - 模拟系统查询受限（`UNAVAILABLE`）或系统中存在其他 VPN 且 LinkFlow 核心无回应：有界退避复查（约 12 秒上限）后停止转圈，**不得显示已连接**，首页提供「重新核对」与「安全断开」双入口；点击「安全断开」仅清理 LinkFlow 自身状态，不影响其他应用 VPN 及用户已保存节点/分流配置。
2. **停止与异常退出残留清理（分别独立验证）**：
   - **正常点击断开（立即撤路由 & 延迟撤路由）**：核对 UI 控制记录、扩展快照、`singbox_config.json`、生效范围回执、计时、速率、通知卡片和全部定时器在确认断开后均已清零，无需重启应用即可立即重连。
   - **系统设置撤销 VPN**：在系统 VPN 设置手动断开后切回 LinkFlow，核对状态直接收敛为未连接，不触发 `SERVICE_RECLAIMED` 误复活。
   - **强制停止 + 冷启动** 与 **强制停止 + 同签名覆盖安装 + 首次冷启动**：核对首次打开期间绝不闪现 `已连接`，系统确认 `NO_VPN` 后自动清掉磁盘旧 `ACTIVE` 快照（且不伪造 `VpnDestroyResult.SUCCEEDED`），用户节点与分流配置无损保留。
   - **快速断开重连 & L3 重建窗口**：核对旧代次迟到回调绝不清掉新会话，活跃 L3 重建不被瞬时 `NO_VPN` 误清。

### 7.2 P2 同机、同网络、同负载对照验收步骤（拔线脱离 USB 供电）

在**同一台 HarmonyOS 7.0 真机、同一 Wi-Fi / 蜂窝网络、同一测试节点、相同屏幕亮度与测试时长**下，拔掉 USB 供电并脱离调试器，分四组对照（A. 无 VPN 基线；B. 对标客户端 ClashBox；C. LinkFlow 普通模式；D. LinkFlow 低功耗模式）：

1. **完全空闲锁屏对照（2 小时 / 8 小时整夜）**：
   - 锁屏期间**禁止**人为制造定时探测或通过 USB 持续轮询；确认 UI 隐藏与灭屏后 `fgTimerId`、动效定时器及 `ReattachVerificationCoordinator` 全部停用（零后台 UI 轮询）。
   - 唤醒后**先直接用纳入分流的应用发起非缓存请求**（记录首包成败、耗时与出口），再打开 LinkFlow 检查状态一致性。
2. **连续切网与恢复对照（至少 3 轮 Wi-Fi ↔ 蜂窝 / 飞行模式）**：
   - 记录原始网络回调数、去重后有效切换数、核心重置次数、是否触发非预期 L2/L3 升级、自动恢复耗时及唤醒/复网后首请求结果。
3. **资源、CPU、唤醒与断开后回落指标**：
   - 分别在测试前、切网峰值、冷却 180 秒及**点击断开后 30 秒**采集（均以脱敏汇总记录）：每小时电量变化（百分点/h，仅采拔线数据）、进程 CPU 时间、系统唤醒次数、设备温升、RSS 内存、FD 总数及分类（socket / eventpoll / 普通文件）、活跃连接数与 Go 协程数。
   - 验收重点：保持 `ohos-go` FD 修复有效、冷却后 FD 与协程不阶梯式增长、断开后隧道/路由/扩展进程与临时配置完全回落至空闲基线。
