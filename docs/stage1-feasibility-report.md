# 阶段一：HarmonyOS 7.0（API 26）官方 API、权限与技术可行性验证报告

> **验证日期**：2026-12-17  
> **目标版本**：HarmonyOS 7.0（API 26.0.0）/ DevEco Studio 26.0.0 Release  
> **当前环境边界**：本云端开发容器（Ubuntu 24.04）未安装 DevEco Studio / HarmonyOS 7.0 SDK，且未连接 HarmonyOS 7.0 真机设备。本文档严格区分 **“官方文档已确认”** 与 **“待真机实测验证”** 两类状态，不将文档结论冒充为真机运行结果。

---

## 1. SDK 与构建基线核对

- **版本映射**：HarmonyOS 7.0 对应官方 **API 26**，配套 IDE 为 **DevEco Studio 26.0.0 Release**。
- **版本号格式要求（API 26.0.0 起）**：
  - 工程级 `build-profile.json5` 中 `compileSdkVersion`、`targetSdkVersion`、`compatibleSdkVersion` 统一使用字符串格式（例如 `"26.0.0"`），并严格满足：
    $$\text{compatibleSdkVersion} \le \text{targetSdkVersion} \le \text{compileSdkVersion}$$
  - `hvigor-config.json5` 与工程级 `oh-package.json5` 的 `modelVersion` 需配置为 `"6.0.0"` 及以上（否则 Hvigor 构建将直接报错）。
  - 若未来需兼容 HarmonyOS 6（API 20–24），所有高于 `compatibleSdkVersion` 的接口必须使用显式 `apiAvailable('26.0.0')`（字面量且独立 `if` 判断）保护；阶段一探针聚焦 HarmonyOS 7.0 验证，直接将 `compatibleSdkVersion` 与 `targetSdkVersion` 对齐为 `"26.0.0"`。
- **模拟器限制**：部分模拟器镜像缺少系统 VPN 授权弹窗组件或 TUN 驱动行为差异明显，**阶段一全部 VPN 与功耗相关验收必须在 HarmonyOS 7.0 真机执行**。

---

## 2. 六大技术验证域详述

### 2.1 验证域一：VPN Extension（`@kit.NetworkKit`：`vpnExtension`、`VpnExtensionAbility`）

- **架构与模型约束**：
  - 仅支持 **Stage 模型**（不支持 FA 模型）。
  - 必须在 `entry/src/main/module.json5` 的 `extensionAbilities` 中声明继承自 `VpnExtensionAbility` 的组件，且 `"type": "vpn"`（建议 `"exported": false`，防止被外部应用直接拉起）。
  - 在 `VpnExtensionAbility` 子进程内**禁止引用部分受限 Kit**（官方附录明确限制 `Contacts Kit`、`Location Kit` 等），防止扩展组件滥用敏感数据。
- **必需权限（最小权限原则）**：
  - `ohos.permission.INTERNET`（`normal` 级别，system_grant）：官方明确指出若未申请此权限，调用 `vpnConnection.create(vpnConfig)` 会返回错误码 `2200003`（System internal error）。
  - `ohos.permission.GET_NETWORK_INFO`（`normal` 级别，system_grant）：用于监听与查询底层物理网络（Wi-Fi / 蜂窝）变化。
- **标准生命周期链路**：
  1. **UI 进程发起**：创建 `vpnExtension.createVpnObserver()`，注册 `onAuthorizationResult(callback)`，随后调用 `vpnExtension.startVpnExtensionAbility(want)`（API 22+ 支持首次启动时通过 `want.parameters` 传递参数）。
  2. **系统用户授权**：若当前应用未被用户授予 VPN 信任，系统弹出原生 VPN 连接授权弹窗；结果通过 `onAuthorizationResult` 返回（`true` / `false`）。
  3. **扩展进程启动**：系统拉起 `VpnExtensionAbility.onCreate(want)`。
  4. **回环防护与建隧**：调用 `const conn = vpnExtension.createVpnConnection(this.context)`；在 API 22+ 上优先调用 `await conn.protectProcessNet()` 保护扩展进程自身出站流量不回环进 TUN（同时在底层原生核心侧结合 `conn.protect(socketFd)` 或 NDK `OH_NetConn_BindSocket` 做双重绑定）。
  5. **创建虚拟网卡**：调用 `const tunFd = await conn.create(vpnConfig)` 获取虚拟网卡文件描述符 `fd`；系统状态栏在隧道激活后显示 VPN 钥匙图标。
  6. **停止与清理**：停止时由 UI 调用 `vpnExtension.stopVpnExtensionAbility(want)`（`bundleName` 必须与本应用一致），并在扩展进程 `onDestroy()` 中调用 `await conn.destroy()` 释放虚拟网卡与内存资源。
- **跨进程隔离约束**：
  - `VpnExtensionAbility` 运行在独立的 Extension 进程，与 `EntryAbility` UI 进程**不共享内存堆与全局变量**。
  - UI 与 VPN 扩展之间的状态同步、控制指令和流量/错误事件必须走显式跨进程通道（如应用私有沙箱目录 `filesDir` 下的原子写快照文件 + 有限行数事件日志，或官方 IPC/Emitter 边界）。
- **多 VPN 与并发约束**：
  - 默认单连接模式：同一时刻系统只允许一个活跃 VPN，重复启动会返回 `2203002`（VPN exist already, please execute destroy first）。
  - API 20+ 提供 `generateVpnId()` 与 `destroy(vpnId)` 支持多 VPN 能力，但官方文档明确注明**当前系统多 VPN 能力仅支持 IPv4**。
  - 异常回收保护：系统检测到发起 `startVpnExtensionAbility` 的应用进程异常退出或 VPN 服务进程被销毁时，会自动停止该 VPN 连接以保障设备网络连通性。
- **官方错误码清单（`vpnExtension`）**：

| 错误码 | 含义 | 排查与合规处理策略 |
| --- | --- | --- |
| `401` | Parameter error | 检查 `Want`、`VpnConfig` 必填字段与参数类型。 |
| `2200001` | Invalid parameter value | 校验 `addresses`、`routes`（如 `family: 1` 为 IPv4、`2` 为 IPv6）、`mtu`（`[576, 1500]`）与包名上限。 |
| `2200002` | Cannot connect to service | VPN 系统服务连接失败；进入 `FAILED` 并提示检查系统服务状态，不死循环重试。 |
| `2200003` | System internal error | 首先检查 `ohos.permission.INTERNET` 是否声明；若已声明则检查内存/系统状态。 |
| `2203001` | VPN creation denied | 官方注明常见于 GUEST 访客用户类型受限；进入 `ACTION_REQUIRED` 并明确告知用户原因。 |
| `2203002` | VPN already exists | 系统已有活跃 VPN（本应用或第三方 VPN）；先清理旧实例或提示用户先断开现有 VPN。 |
| `2203004` | Invalid socket file descriptor | `protect(socketFd)` 传入的 fd 无效或未完成 socket 建立。 |
| `19900001` / `19900002` | IPC / 参数或内部错误 | 校验跨进程参数并记录脱敏上下文。 |

---

### 2.2 验证域二：用户授权机制

- **行为机制**：首次启动第三方 VPN 时，系统强制弹出用户授权确认框；只有用户点击允许后，系统才会触发 `VpnExtensionAbility.onCreate`。
- **交互与状态机约束**：
  - 用户拒绝授权（`onAuthorizationResult(false)`）属于预期用户决策，**严禁在后台或静默循环重试拉起授权弹窗**。
  - 状态机必须立即进入 `ACTION_REQUIRED（需用户操作）`，在界面明确说明需要用户同意系统的 VPN 连接授权，由用户再次手动点击连接。
  - 此外，系统内置 VPN（设置中配置）与应用扩展 VPN 互斥且行为不同；若已有其他 VPN 正在运行，需提示用户先断开后再建立 LinkFlow 连接。

---

### 2.3 验证域三：按已知应用标识分流（`VpnConfig`）

- **公开接口能力（`@ohos.net.vpnExtension` `VpnConfig`）**：
  - `trustedApplications?: Array<string>`：受信任应用 `bundleName` 白名单——配置后**仅列表中的应用流量**根据 `routes` 进入 VPN 隧道。
  - `blockedApplications?: Array<string>`：被阻止/绕过应用 `bundleName` 黑名单——配置后列表中的应用流量**不走 VPN 隧道**，其余应用走 VPN。
  - **互斥铁律**：官方文档明确声明 `trustedApplications` 与 `blockedApplications` **不能同时配置**（同时配置会导致路由规则冲突或校验报错）。
- **API 23+ 配额上限（适用于 HarmonyOS 7.0 / API 26）**：

| `VpnConfig` 字段 | API 23 前上限 | API 23+（含 API 26）上限 | 备注 |
| --- | --- | --- | --- |
| `trustedApplications` | 64 | **256** | 字符串数组，填写鸿蒙 `bundleName` |
| `blockedApplications` | 64 | **256** | 与 `trustedApplications` 互斥 |
| `routes` | 1,024 | **10,000** | `destination.family`: `1` = IPv4, `2` = IPv6 |
| `addresses` | 64 | **2,000** | 虚拟网卡 IP |
| `dnsAddresses` | 64 | **64** | 代理态下发 DNS |
| `mtu` | `[576, 1500]` | `[576, 1500]` | 单位字节 |

- **关键架构注意点**：
  - `isDefaultRoute` 参数决定是否接管默认路由（`0.0.0.0/0` 或 `::/0`）。全量按应用白/黑名单分流时需配合默认路由并保持真实核心对 DNS 与 IPv6 的正确接管（防止 IPv6 泄漏）；若与网段分流（`isDefaultRoute: false`）混用，需通过真机 `netstat -r` / 路由抓包验证优先级与覆盖关系。
  - **不可假设安卓包名与鸿蒙一致**：HarmonyOS 原生应用 `bundleName` 与 Android Package Name 体系不同；且部分海外应用（如 ChatGPT、Gemini、Google 相册、Google 地图、YouTube）可能尚无 HarmonyOS 原生独立包，或运行在兼容层/网页/容器形态下。所有预设应用标识必须经过合法公开渠道或授权真机实测核实，未核实条目必须明确标记为“未验证”。

---

### 2.4 验证域四：已安装应用列表可见性（限制与合规替代方案）

- **官方限制结论**：
  - 旧接口 `@ohos.bundle` 的 `getAllBundleInfo` / `getAllApplicationInfo` 从 API 9 起已废弃，替代接口（`@kit.AbilityKit` 下 `bundleManager.getAllBundleInfo` 及 API 18+ `launcherBundleManager`）**仅向系统应用或持有 `ohos.permission.GET_BUNDLE_INFO_PRIVILEGED` 的特权应用开放**。
  - 在非 MDM / 非特权签名的普通第三方 HarmonyOS 7.0 应用中，**无法枚举设备上全部已安装应用列表**。
- **合规替代方案（不尝试任何绕过手段）**：
  1. **只查自身 + 有限可达性探测**：使用 `bundleManager.getBundleInfoForSelf` 获取自身标识；仅针对用户在 `module.json5` `querySchemes` 中显式声明的少量公开 Scheme，在用户触发时调用 `bundleManager.canOpenLink(url)`（注意系统对 `querySchemes` 数量存在上限约束，不能用来暴力扫描全机应用）。
  2. **独立可更新的分类预设库 + 手动添加**：按 AI 工具、浏览器、邮件、地图、视频、通讯六大类提供常见应用目录，支持搜索、收藏与用户手动输入 `bundleName`；在 UI 上明确展示每条记录的验证状态（`device_verified` / `official_doc` / `unverified`）及系统不开放全量应用列表的原因。
  3. **仅在系统允许时显示安装状态**：不猜测、不虚报第三方应用的安装状态。

---

### 2.5 验证域五：后台生命周期与功耗管理

- **VPN 后台保活的合法边界**：
  - HarmonyOS 不存在“普通应用退后台无限期保活”的私密通道；**唯一合规承载持久化网络转发的后台机制是处于活跃隧道中的 `VpnExtensionAbility`**。
  - **为什么不得滥用 `backgroundTaskManager` 的 `DATA_TRANSFER` 长时任务来空转保活**：
    - 官方文档与校验规范明确要求：`DATA_TRANSFER` 仅用于应用自身进程内非托管的大流量数据传输（持续速率门槛且需在 10 分钟内通过实况窗更新进度，否则会被系统取消）；
    - 若申请 `DATA_TRANSFER` 却仅有低频心跳或无实质数据流，会触发系统一致性校验（如退后台约 60 秒即断开或标记 `use unclaimed mode` 强制终止）；
    - 后台进程持续 10 分钟 CPU 使用率超过 80% 也会触发系统管控挂起或终止；
    - 严禁使用静音音频循环、无业务定位、高频短时任务或定时唤醒循环等违规手段。
- **低功耗工程原则（为阶段 3/6 铺路）**：
  - **UI 离屏零轮询**：在 `EntryAbility.onBackground` 与页面 `onPageHide` 立即停止一切定时刷新、动画与统计采样，仅在用户切回前台时读取一次增量快照。
  - **事件驱动代替轮询**：使用 `NetConnection` 系统回调与扩展进程状态文件事件响应网络变化，避免唤醒 CPU 轮询网卡状态。
  - **系统功耗与事件感知**：通过 `@kit.BasicServicesKit` 的 `power.getPowerMode()`（检测省电模式 `MODE_POWER_SAVE` / 超级省电 `MODE_EXTREME_POWER_SAVE`）、`power.isActive()` 与 `batteryInfo`（`batterySOC`、`batteryTemperature`、`chargingStatus`）配合低功耗策略，并通过 `@kit.PerformanceAnalysisKit` 的 `hiAppEvent` 订阅 `APP_KILLED`、`CPU_USAGE_HIGH`、`RESOURCE_OVERLIMIT` 等系统终止/资源事件记录真实原因。
  - **不虚构功耗指标**：在阶段三与阶段六完成同一手机 24h / 48h / 72h 对照测试前，不承诺任何虚构的省电百分比或后台存活率。

---

### 2.6 验证域六：Wi-Fi 与移动网络切换

- **系统监听机制**：
  - 通过 `@kit.NetworkKit` 的 `connection.createNetConnection()` 订阅默认物理网络事件：`netAvailable`、`netCapabilitiesChange`、`netConnectionPropertiesChange`、`netBlockStatusChange`、`netLost`、`netUnavailable`。
  - 需注意区分系统默认网络切到 VPN 虚拟网卡与底层物理载体（`BEARER_WIFI` vs `BEARER_CELLULAR`）切换，避免误把 VPN 建隧本身识别为物理网络切换。
- **出站 Socket 防回环与物理网络绑定**：
  - 在 `VpnExtensionAbility` 内优先调用 `vpnConnection.protectProcessNet()`（API 22+）；
  - 同时在 C/Go 原生核心层对每个出站 Socket 使用 `vpnConnection.protect(fd)` 及 NetworkKit NDK 接口（`OH_NetConn_GetAllNets` + `OH_NetConn_GetNetCapabilities` + `OH_NetConn_BindSocket`）显式绑定到当前可用的非 VPN 物理网络（Wi-Fi 或蜂窝），确保即使在网络切换瞬间也不会发生路由回环或误走旧网卡。
- **合规重连策略**：
  - 由 `netAvailable` 事件触发受控重连，而非断网期间高频定时器轮询；
  - 受用户“网络切换时自动重连”设置控制；当无可用网络（`netLost`/`netUnavailable`）时暂停重连等待系统恢复通知，恢复后采用带随机抖动的指数退避（例如 `1s -> 2s -> 4s -> 8s -> 16s`，上限封顶），避免耗电与服务端风暴。

---

## 3. 阶段一核对状态总表

| 验证项 | 官方文档状态（API 26） | 本地自动化检查 | 真机实测状态 | 说明 / 限制 |
| --- | --- | --- | --- | --- |
| SDK/工程配置规范 (`26.0.0`, `modelVersion >= 6.0.0`) | **已确认** | **已验证**（`scripts/verify_stage1.py`） | 待 DevEco 编译安装 | 云端无 DevEco Studio |
| `VpnExtensionAbility` 声明、权限与 TUN `create()` | **已确认** | **已验证**（`module.json5` + `VpnConfigRules.ets`） | **待真机验证** | 需真机测 `fd >= 0`、`protectProcessNet()` 与错误码 |
| 首次 VPN 用户授权弹窗与拒绝态 (`onAuthorizationResult`) | **已确认** | 逻辑已实现 | **待真机验证** | 模拟器常缺失授权弹窗组件 |
| `VpnConfig` 按应用分流 (`trustedApplications` / `blockedApplications`, 256 上限) | **已确认** | **已验证**（`tests/stage1/stage1_logic.test.mjs`） | **待真机验证** | 需真机实测与真实 `bundleName` 拦截效果 |
| 设备完整已安装应用列表获取 | **已确认受限**（仅系统/特权应用） | 预设库与脱敏/未验证标记已测 | **待真机验证** | 普通应用走预设库 + 手动添加 + 有限 `canOpenLink` |
| 后台生命周期、锁屏、系统回收与功耗采样 | **已确认受管控** | 离屏停止轮询逻辑已实现 | **待真机验证** | 需真机观察熄屏/24h 内存与 `hiAppEvent` |
| Wi-Fi ↔ 蜂窝网络切换与物理网卡重绑 | **已确认** | 网络事件结构已实现 | **待真机验证** | 需真机切换 Wi-Fi/5G 验证 `netAvailable` 与 NDK 绑定 |
