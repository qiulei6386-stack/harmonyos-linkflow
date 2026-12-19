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
