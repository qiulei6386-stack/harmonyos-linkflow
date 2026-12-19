# LinkFlow 客户端改进与验收清单

2026 年 12 月 19 日 · [竞品分析](competitive-analysis-2026-12-19.md) · [代码基线 2e97ca1](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4) · HarmonyOS 7.0 / API 26 / ArkTS / sing-box

**用户要能选对应用、看懂实际生效范围、锁屏后继续使用，断开后不再重连。** 下文列出待开发任务。先交付 P0 回归修复，再分批补齐 P1、P2。保留已保存的节点、分流选择和用户偏好，升级不扩大接管范围。每批附变更、可重跑测试和已知限制。

## P0 连接与资源

<a id="reconnect"></a>
### 重新开启自动重连

在同一会话中，关闭自动重连会调用 [onUserManualStop](../app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets#L1523-L1531)。[恢复执行器](../app/entry/src/main/ets/core/GradedRecoveryExecutor.ets#L497-L508)随之清除连接意愿。重新打开开关后，执行器的[故障入口](../app/entry/src/main/ets/core/GradedRecoveryExecutor.ets#L658-L665)仍可能拒绝调度。

在 Node 24 下离线加载当前 RetryScheduler、GradedRecoveryExecutor 和扩展中处理 UPDATE_AUTO_RECONNECT 的原始方法片段，替换系统消息桥与时钟。未连接真机或访问网络。这是逻辑层的对照结果。

| 同一会话中的操作 | 开关 | 连接意愿 | 注入一次相同故障后的调度 |
| --- | --- | --- | --- |
| 初始开启 | 开 | 是 | 1 次，L1，延迟 1,500 ms |
| 关闭 | 关 | 否 | 保持无任务，按开关跳过故障 |
| 关闭再开启 | 开 | 否 | 0 次，错误地当作已停止或已撤权 |

复现时沿用[现有假时钟夹具](../tests/stage2/2026-12-18-round3/recovery-timing-repro.mjs)。每组使用独立夹具，调用一次 `startSession(1, true)`。实验组按序传入同一界面实例、同一代次、递增序号的关和开命令。两组均在开启时调用 `reportFault(1, 'sample_fault', 'TEST', 'still_down')`，核对队列、级别和连接意愿。修复时让回归用例实际经过生产命令处理逻辑。

- [ ] 分离用户保持连接的意愿、自动重试偏好、授权和网络可用性。关闭仅取消自动恢复，保留正常隧道。重新打开后下一次有效故障只调度一次，健康时不重建。
- [ ] 覆盖初始关闭、连续开关、旧命令迟到、多次重复故障、离线暂停、重建超时。真实手动断开、撤权和终止态不能被迟到回调或偏好变更复活。
- [ ] 切网按物理网络代次合并。健康切网不消耗恢复等级，持续故障按已有策略逐级升级。核心启动、旧统计和直连回退不能当作业务恢复成功。
- [ ] 覆盖强停、原位升级、撤权、其他 VPN 接替、系统查询超时。核对有时限，未知时提供重试，不把过期快照显示成已连接。断开后清除本次会话回执、速率、定时器和旧连接，保留历史统计和用户配置。

## P0 让用户看懂智能分流

- [ ] 第一层回答“哪些应用使用 LinkFlow”。保留仅所选、绕过所选、全应用模式。默认沿用现有选择，扩大全机范围前明确确认。仅所选没有有效应用时拒绝连接。支持按名称和别名找应用，自动匹配与手动勾选并存，安装不可见时允许选择已知预设，无须填包名。
- [ ] 第二层回答“选中的应用怎么联网”。自动按网站分流时仍能添加应用、指定节点和设置直连例外。用简短示例说明优先级、冲突和未命中时的行为。保留仅网站、原生应用、容器宿主之间的区别。指定节点失效时提示处理，禁止静默换成直连。
- [ ] 合并[分流页面](../app/entry/src/main/ets/ui/SplitTunnelTabView.ets#L504-L534)和[数据层](../app/entry/src/main/ets/core/SplitTunnelStore.ets#L669-L691)重复的状态拼接。主列表只给一个结论，安装可见性、规则回执、流量和出口证据放在详情。首页、通知与分流页使用同一会话状态。

| 可核实的事实 | 主界面示例 |
| --- | --- |
| 未连接，已勾选卓易通 | 已选择，连接后生效 |
| 当前连接仍使用旧名单 | 范围有变化，重连后生效 |
| 本次连接的名单和规则均收到匹配回执 | 卓易通的规则已生效 |
| 缺少当前回执或确认超时 | 尚未确认，点此检查 |
| 只支持域名规则 | 仅匹配该网站，需先选使用它的应用 |

- [ ] 按[容器验收矩阵](container-host-acceptance-plan.md)验证华为浏览器、QQ、微信、出境易和卓易通分别选中与排除的行为。以 Google 翻译、相册、WhatsApp、Facebook、X 为样例验证网站规则、精确子域优先级、DNS 与指定节点的一致性。应用归属不明时显示未知。宿主连接不能证明所有内部应用走同一出口。
- [ ] 自动化覆盖空名单、旧回执、失效节点、混合名单、规则冲突、IPv6 与 UDP 未覆盖、切网及配置回滚。用合成数据，不采集手机应用清单或用户内容。

## P0 低功耗与锁屏保活

静态复核发现[省电策略](../app/entry/src/main/ets/core/PowerPolicyEngine.ets#L265-L306)给出刷新与指标同步间隔，但[首页计时器](../app/entry/src/main/ets/pages/Index.ets#L615-L628)固定为 1.5 秒，[常规指标同步](../app/entry/src/main/ets/core/ConnectionController.ets#L2074-L2085)固定为 3 秒。需要先验证策略实际生效情况。下列为工程目标，尚无拔线耗电结论。

- [ ] 让调度器实际使用策略值。用假时钟验证正常档、低功耗档、热控、后台和息屏的回调与跨进程请求次数。低功耗前台按现策略 UI 间隔至少 5 秒，常规指标同步至少 6 秒。区分单次用户操作、限时状态核对与常规刷新，禁止重复注册。
- [ ] 分开传递用户偏好和系统临时限制。核对冷启动、切前后台、热控解除、核心重启后实际档位。静态页、后台、息屏不做周期性 UI 刷新或可选探测。有真实传输时保持吞吐，结束后自动降档。保留必要的网络事件和会话回收。
- [ ] 依赖系统允许的 VPN 生命周期与事件回调。断网暂停无效重试，网络恢复后去重并有限退避。避免常亮、静音音频、假任务、频繁心跳或无意义的通知刷新。用户主动停止后取消待办工作。

## P1 常用功能

| 功能 | 已有基础 | 要交付和验证的增量 |
| --- | --- | --- |
| 批量延迟检测 | [单节点 TCP 耗时](../app/entry/src/main/ets/pages/Index.ets#L1403-L1421)、排序 | 按订阅或当前筛选手动发起，限制并发，显示进度、超时、失败和取消。退后台、离页及删除配置时停止，迟到结果不能污染新列表。分开显示 TCP 可达与真实代理可用。 |
| 订阅管理 | [用量、总量、到期日期](../app/entry/src/main/ets/ui/ProfilesTabView.ets#L223-L258)和[手动刷新确认](../app/entry/src/main/ets/pages/Index.ets#L1584-L1694) | 补剩余量、即将用完、临期和过期提示。缺少统计字段时显示未知，不能把缺失值当成 0 推算满额。逐订阅自愿开启到期刷新，前台按需触发，去重、退避、可关。涉及删除在用节点、改变绑定或出口时先预览再确认，失败保留旧配置。 |
| Clash 导入 | [解析节点](../app/entry/src/main/ets/core/AirportSubscriptionParser.ets#L691) | 预览可导入、跳过和冲突的分组及规则。先支持语义一致的子集，给不支持项明确原因。取消及失败时原配置完整，不能静默改出口。 |
| 语言与快捷操作 | 简体中文、通知栏动作 | 补繁体中文及英文资源，覆盖首次使用、分流、错误提示、通知及长文案。核实系统能力后加入桌面卡片和实况窗，复用连接状态与动作，权限不足时保留应用内入口。 |

## P2 迁移、设备适配和分发准备

- [x] （代码与离线实测加密回归已完成；`@kit.CryptoArchitectureKit` 真机实测待补）提供用户发起的加密备份与恢复（[`EncryptedBackupService.ets`](../app/entry/src/main/ets/core/EncryptedBackupService.ets) + [`HarmonyCryptoBackupBackend.ets`](../app/entry/src/main/ets/services/HarmonyCryptoBackupBackend.ets)），导入前校验格式、版本、完整性与冲突，覆盖错误口令、损坏密文、取消与原子回滚；默认排除节点凭据、订阅地址和本机密钥并明示需补录/重授权项。
- [x] （策略与离线断点回归已完成；折叠屏/平板/横屏/大字体真机待测）补平板、折叠屏、横屏、大字体和底部安全区适配（[`ResponsiveLayoutPolicy.ets`](../app/entry/src/main/ets/core/ResponsiveLayoutPolicy.ets)），未实测机型显式保留 `pending_real_device_verification`。
- [x] （构建与升级文档及模板已补齐；本机 DevEco 26 无签名构建待执行）准备无签名 HAP 的可复现构建步骤、校验值生成、对应源码、第三方许可、升级与回退说明（[`unsigned-hap-build-and-upgrade.md`](unsigned-hap-build-and-upgrade.md)），以及 10 轮切网与 2h/8h 四组拔线对照脱敏模板（[`tests/stage2/templates/`](../tests/stage2/templates/)）。

## 实施进度摘要（云端离线回归与待真机项）

- **RC1（`7ba3b5a`）**：分流单主状态收敛、控制状态与真实扩展一致、发现冷却与 RC 合规检查。
- **P0（`a03b227`）**：
  - 修复同一会话自动重连 `开→关→开` 失效（`UPDATE_AUTO_RECONNECT` 与 `GradedRecoveryExecutor.setAutoReconnectEnabled` 解耦 `userDesiresConnected`），生产路径假时钟回归通过（[`p0_reconnect_toggle_and_power_sched.test.mjs`](../tests/stage2/p0_reconnect_toggle_and_power_sched.test.mjs)）。
  - 抽取单一状态拼接来源 [`PresetCardStatusFormatter.ets`](../app/entry/src/main/ets/core/PresetCardStatusFormatter.ets)，并在 [`ProfileConfigManager.ets`](../app/entry/src/main/ets/core/ProfileConfigManager.ets) 对失效专用节点显式拒连（`ERR_DEDICATED_NODE_INVALID`，禁止静默直连），9 个重点对象与边界离线回归通过。
  - [`PowerDrivenRefreshScheduler.ets`](../app/entry/src/main/ets/core/PowerDrivenRefreshScheduler.ets) 与 `ConnectionController.maybeRequestMetricsSync` 接入 `PowerPolicyEngine`（低功耗前台 UI ≥ 5s、指标同步 ≥ 6s，静态页/后台/息屏为 0），用户低功耗偏好与系统临时热控分离。
- **P1（`ff82853`）**：
  - 按组/列表批量 TCP 延迟检测（限并发 3、取消与离页/删节点即停并丢弃迟到结果，严分 TCP 连通与代理可用）。
  - 诚实订阅余量/临期/过期评估（缺失字段保持 `-1`/未知，绝不当 0 推算满额）与逐订阅可选前台自动检查（去重、退避、变更差异确认含受影响应用绑定）。
  - Clash `proxy-groups:` + `rules:` 兼容预览（安全子集可选导入、默认关闭、不支持项写明原因、冲突提示、取消不改配置）。
  - 简体中文 / 繁體中文 / English 本地化与桌面卡片/实况窗状态降级适配层（真机渲染待测）。
- **P2（`4af329e`）**：PBKDF2-SHA256 + AES-256-GCM 加密备份恢复（默认排除凭据/URL/密钥）、响应式断点与多形态能力矩阵、无签名 API 26 构建升级手册、10 轮切网与 2h/8h 四组拔线对照模板。
- **本轮真实系统接入与边界修复（基于 `4af329e`，共 6 批 + 静态审阅修正；按指令本轮仅做开发与静态审阅，未运行任何自动化测试或真机测试，先前轮次结果不计为本轮通过）**：
  1. **智能分流（`e48ca62`）**：容器勾选默认保留原有已选应用（如华为浏览器），明确区分「添加到当前名单」与「仅使用这个容器」并提供变更预览与无副作用取消；混合名单强制拒绝容器专属全走节点策略；对共享服务/域名应用（如 YouTube / YouTube Music 共用 `google_youtube`）增加冲突检测、显式确认与生效同步，消除 UI 与底层路由分叉。已补 [`p0_split_container_and_shared_node.test.mjs`](../tests/stage2/p0_split_container_and_shared_node.test.mjs)（待运行）。
  2. **保活与省电（`a1cbe66`）**：冷启动、新会话、L2/L3 重建完整透传 `userLowPowerMode` / `autoReconnectEnabled` 等用户偏好（不再将热控临时档写回用户偏好）；`ProbeBridge` 拆分独立原子 `ui_runtime_prefs.json` 与命令文件，避免 `SYNC_METRICS` 覆盖偏好设置；扩展双监听偏好与命令文件、增加单会话去重与回执字段、写失败重试与静态子页停刷。已补 [`batch2_power_prefs_bridge.test.mjs`](../tests/stage2/batch2_power_prefs_bridge.test.mjs)（待运行）。
  3. **订阅与测速（`b99570c`）**：前台订阅到期检查改为按源公平串行并独立持久化检查时间与流量余量（消除饿死与无变更重复刷）；`computeSubscriptionRefreshDiff` 按真实增删改与精确应用绑定计算影响；批量测速取消立即中止底层 TCP 套接字并按跨批次信号量限并发、隔离旧批次返回；Clash `DOMAIN` 与 `DOMAIN-SUFFIX` 严格区分，未知目标和 `relay` 组拒绝映射代理，导入失败 100% 原子回滚。已补 [`batch3_sub_latency_clash.test.mjs`](../tests/stage2/batch3_sub_latency_clash.test.mjs)（待运行）。
  4. **加密备份文件读写（`f9effe7`）**：移除截断 420 字符密文展示，接入 `@kit.CoreFileKit` `picker.DocumentViewPicker(context).save/select` 与 `fileIo` 有界短读写（2 MiB 上限、空数组取消、`finally` 关闭 FD）及异步 `@kit.CryptoArchitectureKit`；导出、恢复及旧版 v1 备份统一剥离旧设备范围确认指纹与回执，清理缺失的节点绑定，如实校验双存储回滚结果。已补 [`batch4_backup_file_and_restore.test.mjs`](../tests/stage2/batch4_backup_file_and_restore.test.mjs)（待运行）。
  5. **桌面卡片与实况窗（`782ab4a`）**：补齐 `module.json5` `LinkFlowFormAbility` 声明、`form_config.json`（`updateEnabled: false` 纯事件驱动）、[`LinkFlowFormAbility.ets`](../app/entry/src/main/ets/formability/LinkFlowFormAbility.ets) 与 [`LinkFlowWidgetCard.ets`](../app/entry/src/main/ets/widget/pages/LinkFlowWidgetCard.ets)（过期 > 90s 自动退回「正在核对连接」，断开清理，点击经 `EntryAbility` 走正规授权路径）；[`HarmonyQuickSurfaceService.ets`](../app/entry/src/main/ets/services/HarmonyQuickSurfaceService.ets) 真实探测 `SystemCapability.Ability.Form`、`SystemCapability.LiveView.LiveViewService` 与 `liveViewManager.isLiveViewEnabled()`。**平台准入边界**：HarmonyOS SDK 26.0.0.105 实况窗场景枚举未提供 VPN 专项场景，按规范不冒充外卖/打车/航班/计时器等无关场景，自动降级为标准通知与桌面卡片。已补 [`batch5_form_widget_and_liveview.test.mjs`](../tests/stage2/batch5_form_widget_and_liveview.test.mjs)（待运行）。
  6. **多语言与多端适配（`a58eaf9`）**：新增 [`HarmonyLocaleService.ets`](../app/entry/src/main/ets/services/HarmonyLocaleService.ets) 接入 `@kit.LocalizationKit` `i18n.System.getSystemLanguage()`；`EntryAbility` 监听 `onConfigurationUpdate`（语言 + `fontSizeScale`）、`window.getWindowAvoidArea(TYPE_SYSTEM / TYPE_NAVIGATION_INDICATOR)`、`avoidAreaChange` 与 `windowSizeChange`（并在 `onWindowStageDestroy` 注销）；六界面、通知栏正文及动作按钮全量支持简/繁/英即时切换与响应式断行/大字/平板适配（单层安全区避让，不重复叠底距），`module.json5` 声明 `["phone", "tablet"]`。已补 [`batch6_i18n_and_device_adapt.test.mjs`](../tests/stage2/batch6_i18n_and_device_adapt.test.mjs)（待运行）。
  7. **静态类型与闭环审阅修正（`f272a76`）**：全量静态审阅 84 个 `.ets` 源文件，修正 `AppExceptionRecord` 字段、`StoredProfileMeta.profileId`、`JsonStorageBackend` 导入、`LocalizedStringsBundle` 键名及各测试转译依赖闭环。
- **明确待晚间本机与真机统一验收项（本轮均未执行）**：
  - [ ] 运行全量自动化门禁：`python3 scripts/verify_stage1.py`、`python3 scripts/verify_stage2.py`、`node --test tests/stage2/*.test.mjs` 及 Go 核心竞态测试（含本轮新增 6 份回归）。
  - [ ] 本机 DevEco Studio 26（SDK 26.0.0.105 / API 26）无签名 Debug / Release HAP 编译（含新增 `LinkFlowFormAbility`、`LinkFlowWidgetCard`、`@kit.CoreFileKit`、`@kit.FormKit`、`@kit.LiveViewKit`、`@kit.LocalizationKit` 编译通过核验）。
  - [ ] 真机实测加密备份文件保存/打开与取消/大文件拒绝、桌面卡片添加/状态同步/过期退回核对/断开清理/移除、实况窗能力探测诚实降级、简繁英系统语言与 1.5x 大字/横屏/平板窗口避让区表现。
  - [ ] 容器宿主（出境易/卓易通）混合名单与共享服务（YouTube/YouTube Music）真机交互核对，及 9 项重点应用四层路径核对。
  - [ ] 10 轮连续切网资源回落与 2 小时筛查 + 8 小时四组拔线锁屏对照（未实测前不做省电或保活领先结论）。
- **本轮静态审阅 8 项 P0/P1 专项修复（基于 `da3502b`，按用户指令本轮仅做开发、编写回归与纯 Python 静态审阅，未运行任何自动化测试、编译或真机操作）**：
  1. **P0 #1 精确域名跨进程统一（`363077f`）**：`SplitScopeFingerprint`、`ProbeModels`、`SystemProbeService`、`ConnectionController`、`LinkFlowVpnExtensionAbility`、`SplitTunnelStore`、`EncryptedBackupService` 与分流页统一传递并校验类型化的 `userProxyExactDomains` / `userDirectExactDomains`（保留扩展强校验，绝不跳过确认），补齐精确主机名展示/编辑/删除/回滚/备份恢复与旧记录兼容。已补 [`p0_exact_domain_parity.test.mjs`](../tests/stage2/p0_exact_domain_parity.test.mjs)（待运行）。
  2. **P0 #2 & #3 容器模式保留、服务溯源与按服务拆分共享出口（`429ea06`）**：容器「添加」在 `ALL_APPS` 提示已覆盖、在 `BYPASS_LIST` 仅调整该宿主排除项并保留其余应用与原模式（仅明确选「仅使用这个容器」才替换）；移除给仅网站服务指定节点时静默加入华为浏览器的副作用；新增 `containerDerivedServiceIds` 精确区分手动与推荐来源；新增按服务级 `serviceNodeOverrides` 拆分共享出口（如 Google TV 共用 `google_play` + `google_youtube` 仅影响共用服务、不误改 `google_play`），失效专用节点继续阻断且绝不静默直连。已补 [`p0_container_and_service_split.test.mjs`](../tests/stage2/p0_container_and_service_split.test.mjs)（待运行）。
  3. **P0 #4 & #5 偏好修订优先、有界关键命令队列、冷启动快捷重连与卡片缓存同步（`8b2925f`）**：新增 [`RuntimeCommandQueue.ets`](../app/entry/src/main/ets/common/RuntimeCommandQueue.ets)，修复扩展 `resolveInitialUserPreferences` 被旧启动参数覆盖问题；分离可合并 `SYNC_METRICS` 与 16 条有界 FIFO 关键命令队列（`ui_runtime_cmd_queue.json`）及受理/拒绝回执，修复 `ConnectionController` 写失败仍进入重连；卡片/通知冷启动快捷重连统一复用首页授权、配置检查与旧会话等待释放流程；移除卡片签名中的秒级时长并在 `WidgetSyncCoordinator` 缓存注册表且仅对失败卡片有限重试。已补 [`p0_prefs_queue_and_quick_surface.test.mjs`](../tests/stage2/p0_prefs_queue_and_quick_surface.test.mjs)（待运行）。
  4. **P1 #6 订阅修订复核、TCP/通道测速分离、Clash 组显式映射与原子回滚（`7f49ecd`）**：订阅请求完成与确认前复核来源存在性、修订号、URL 与自动刷新开关；严格分离端口 TCP 延迟（`lastTcpLatencyMs`）与实测通道延迟（`lastVerifiedLatencyMs`），单节点与批量测速共享全局并发槽位与取消令牌；Clash `select`/`url-test`/`fallback`/`load-balance` 默认跳过并提供每组 3 态内联显式映射（`跳过` / `跟随主节点` / `直连`，`relay` 不可映射代理），节点与规则导入失败整批原子回滚。已补 [`p1_sub_latency_clash_atomic.test.mjs`](../tests/stage2/p1_sub_latency_clash_atomic.test.mjs) 并更新既有回归（待运行）。
  5. **P1 #7 & #8 备份缺失节点处理与漂移复核、六界面三语补齐与纯本地线路预测（`4693876`）**：备份导入打开/取消文件选择器时立即清理旧预览，缺失应用/服务节点绑定支持逐项「改绑本机节点 / 停用该项规则 / 改为跟随主节点」，确认前比对 `liveBaselineHash`（漂移返回 `ERR_BACKUP_PREVIEW_STALE` 并刷新最新差异、不覆盖本机配置，仍剥离旧设备范围确认）；补齐六界面及弹层/空态/按钮的简/繁/英三语绑定；新增零联网、零落盘、零日志的纯本地 [`LocalRoutePredictor.ets`](../app/entry/src/main/ets/core/LocalRoutePredictor.ets)（「会走哪条线路」对比当前生效会话与草稿，离开页面即清空输入，明示仅为本地规则推算）。已补 [`p1_backup_i18n_and_route_predict.test.mjs`](../tests/stage2/p1_backup_i18n_and_route_predict.test.mjs)（待运行）。
  6. **既有测试桩对齐（`d80fb8a`）**：纯 Python 静态审阅发现 4 份既有 `extractMethods` 回归需同步绑定 `RuntimeCommandQueue` 与控制器代次辅助函数，已一并修正；全仓 37 处改动通过纯 Python DevEco 26 严格 ArkTS、导入导出、UI 属性绑定、4 语言 `string.json` 与脱敏/禁语检查（0 错）。
- **晚间本机与真机待验增补项（以上 6 批均待运行）**：
  - [ ] 运行 `python3 scripts/verify_stage1.py`、`python3 scripts/verify_stage2.py`、`node --test tests/stage2/*.test.mjs`（含新增 5 份 `p0_*`/`p1_*` 回归与 4 份对齐桩）及 Go 竞态测试。
  - [ ] 本机 DevEco Studio 26（API 26 / SDK 26.0.0.105）Debug & Release 无签名构建（核验 `RuntimeCommandQueue`、`LocalRoutePredictor`、新增备份选择与三语绑定编译零报错）。
  - [ ] 真机核验精确域名导入建隧、容器添加不改 `ALL_APPS`/`BYPASS_LIST`、Google TV 与 Play 商店按服务拆节点、授权等待期切低功耗/自动重连、冷启动卡片快捷重连、订阅删源/切自动刷新防串写、Clash 组映射原子回滚、备份漂移复核与缺失节点改绑、三语全界面切换及「会走哪条线路」本地推算。
- **本轮增补 P0 及 1–4 项专项修复（基于 `a65b03a`，按指令保持仅开发、编写回归与纯 Python 静态审阅，未运行测试/编译/真机操作）**：
  1. **P0 停旧再启统一门禁与自动重连关闭干净路径（`0745a62`）**：新增 [`RebuildGateCoordinator.ets`](../app/entry/src/main/ets/core/RebuildGateCoordinator.ets)，统一自动恢复（`executeAutoRecovery`）、通知栏重连（`handleNotificationAction('reconnect')`）与桌面卡片重连（`Index.handleQuickSurfaceAction` -> `requestExternalConfirmedReconnect`）走同一套 `requestConfirmedRebuild` 停止确认门禁；仅当同 `(stopGeneration, ctrlGeneration, requestId)` 确认停止后才启动一次，失败/超时/撤权/手停一律中止且不死锁串行队列，启动前复核网络/用户意愿/自动重连开关/配置修订号且重试计数仅记一次；`ReconnectPolicy` 与 `ConnectionController` 在 `autoReconnectEnabled=false` 时不再先进入 `RETRYING` 或累计虚假重试，保留健康隧道、真实断开直入 `FAILED` 并提示手动连接。已补 [`p0_stop_confirmed_rebuild_and_autoreconnect.test.mjs`](../tests/stage2/p0_stop_confirmed_rebuild_and_autoreconnect.test.mjs)（待运行）。
  2. **增补项 1 & 2 完整规则包线路预测与 IPv6 运行时真实边界（`ca2694f`）**：[`LocalRoutePredictor.ets`](../app/entry/src/main/ets/core/LocalRoutePredictor.ets) 接入 `RulePackManager` 同版本完整国内域名/IP 规则包（`LocalRouteRulePackContext`），主节点/专用节点与 DNS 标签与 `ProfileConfigManager` 完全一致（主节点 `proxy`/`dns-remote`，专用节点 `buildOutboundTagForProfile`/`buildDnsTagForProfile`），主节点或专用节点已删/不可用返回 `blocked_invalid_node`（「暂不能连接」），智能分流未命中域名标明 `depends_on_dns_resolution`（「取决于解析结果」，零网络/DNS/落盘），当前生效快照不可用时显式显示 `active_snapshot_unavailable`（「当前生效配置未知」，禁止用草稿替代）；同步修正 `ConnectionController` `enableIpv6Rules: false` 与 `SystemProbeService` `acceptIpv6: false` 对齐，扩展持久化 `appliedAcceptIpv6`/`ipv6CoverageState`/`metricsSampleSeq`，并在 `ConnectionDiagnostics`、`LocalRoutePredictor`、首页、分流页与诊断页诚实说明 IPv6 边界（绝不因规则含 IPv6 宣称确定出口或自动扩大覆盖）。已补 [`p1_route_pack_and_ipv6_truth.test.mjs`](../tests/stage2/p1_route_pack_and_ipv6_truth.test.mjs)（待运行）。
  3. **增补项 3 「检查连接」新鲜快照等待、失效作废与外部应用路径（`6d664a2`）**：`LinkFlowVpnExtensionAbility` 每次 `SYNC_METRICS` 递增 `metricsSampleSeq` 并即时广播事件唤醒；`ConnectionController` 新增事件驱动、有界超时的 `awaitFreshExtensionSnapshot`（零后台轮询）与 `verifyEpoch` 作废机制（切网/换节点/断开立即作废迟到结果，绝不记入新节点）；保守浏览器单选（不含 LinkFlow 自身）绝不静默扩权，直接接入 `beginExternalAppVerificationAsync` / `completeExternalAppVerificationAsync` 引导用户去已选应用打开新页面再回看结果；无独立出口证明时总 TUN 收发增量仅报 `TRAFFIC_OBSERVED_EGRESS_UNCONFIRMED`（「已观察到流量，出口未确认」）；`EndToEndProbeService` 与 `ConnectionDiagnostics` 将采样超时（`VERIFY_SAMPLE_TIMEOUT`）、HTTP 3xx 跳转与单站异常（`TARGET_ERROR`）与断流/直连隔离，绝不误触发重建；同步加固 `LinkFlowVpnExtensionAbility` 与 `ConnectionController` 以兼容冻结的 Round 4 复现桩。已补 [`p1_verify_connection_and_external_flow.test.mjs`](../tests/stage2/p1_verify_connection_and_external_flow.test.mjs)（待运行）。
  4. **增补项 4 备份恢复后运行时偏好同步与回滚重同步（`8a8de1a`）**：[`AppSettingsStore.ets`](../app/entry/src/main/ets/core/AppSettingsStore.ets) 新增 `analyzeRestoreRuntimeSync` 区分即时生效项与需重连项；[`Index.ets`](../app/entry/src/main/ets/pages/Index.ets) 抽出 `applySettingsSnapshotToRuntime` 在备份恢复成功与失败/回滚两条路径统一同步 `allowBackgroundRun`、`lowPowerModeEnabled`、`autoReconnectOnNetworkSwitch`、`allowFreeOsMemoryOnDrop`、主题、语言、前台定时器、通知与桌面卡片；连接中若 MTU 或分流范围变动仅提示重连生效，绝不自动断开或自动确认扩大范围。已补 [`p1_backup_restore_runtime_sync.test.mjs`](../tests/stage2/p1_backup_restore_runtime_sync.test.mjs)（待运行）。
- **晚间统一验收追加清单（以上 4 批均未运行）**：
  - [ ] 执行全量门禁：`python3 scripts/verify_stage1.py`、`python3 scripts/verify_stage2.py`（含新增 4 份增补回归及冻结 Round 3/4/7 复现脚本）、`node --test tests/stage2/*.test.mjs` 与 Go 竞态测试。
  - [ ] 本机 DevEco Studio 26（API 26 / SDK 26.0.0.105）Debug & Release 无签名构建。
  - [ ] 真机核验：延迟释放/停失败/手停抢占下重建门禁、自动重连关→断网不卡重试、完整国内规则包与未知生效快照下「会走哪条线路」、IPv6 地址在 IPv4-only 隧道边界提示、默认浏览器单选下「检查连接」去浏览器开新页回看「已观察到流量，出口未确认」及切网/换节点作废迟到结果、连接中恢复备份与失败回滚时全量偏好/主题/语言/通知/卡片同步。
- **本轮静态复核 8 项 P0/P1 差距修复（基于 `770ad44`，逐项对照 `a65b03a` 复核清单实施；按指令本轮仅做开发、编写回归与全仓深层 Python 静态类型/调用/接口字面量审阅，未执行任何编译、测试或真机操作）**：
  1. **P0 #1 & #2 静态类型调用与服务绑定规范统一（`0273d64`）**：修复 `pages/Index.ets` 6 处未定义 `syncQuickSurfaceState(true)` 调用统一改走 `updateQuickSurfaceStatusText(true)`；在 `ReconnectPolicy.ets` 补齐 `isAutoReconnectEnabled()` 并在 `ConnectionController.ets` 统一单一开关真相；将 `ServiceNodeOverrideRecord`（`serviceId`/`profileId`/`profileNameHint`/`updatedAtMs`）与 `AppServiceNodeBinding`（含必填 `stableId`/`appName`）在 `SplitTunnelStore.ets`、`EncryptedBackupService.ets`、`LocalRoutePredictor.ets` 及 [`p1_backup_i18n_and_route_predict.test.mjs`](../tests/stage2/p1_backup_i18n_and_route_predict.test.mjs) 全面对齐（兼容旧备份字段、零 `any`/强转/伪造归属）。
  2. **P0 #3 删节点/删订阅/更新移走节点一致性与单次原子持久化（`30d6023`）**：`SplitTunnelStore.clearProfileReferences` / `previewProfileReferenceImpact` 同步清理并预览 `serviceNodeOverrides`、`appExceptions` 及已确认/可撤销/已应用快照，保留无关服务、绝不擅自改直连且防止重启或撤销复活已删引用；首次专用绑定与容器选择统一构造候选、校验后单次原子落盘并检查回滚。已补 [`p0_node_cleanup_and_atomic_persist.test.mjs`](../tests/stage2/p0_node_cleanup_and_atomic_persist.test.mjs)（待运行）。
  3. **P0 #4 扩展回执门禁恢复、有界队列溢满拒绝、后台最新快照与多卡片串行落盘（`719ffd6`）**：`ConnectionController` 仅在收到匹配 `(generation, uiInstanceId, seq, action)` 的扩展受理回执后进入 `RETRYING`，拒绝/超时有界落地、零高频轮询；`RuntimeCommandQueue` 队满显式返回 `ERR_CMD_QUEUE_FULL`（绝不静默丢弃仍报成功），及时回收已处理回执并确保同代扩展重启不重放、旧偏好指令不覆盖新修订；`Index.ets` 退后台改读最新控制器快照；`WidgetAndLiveViewAdapter.ets` 与 `HarmonyQuickSurfaceService.ets` 按单调版本串行合并异步卡片写入。已补 [`p0_receipt_queue_and_widget_order.test.mjs`](../tests/stage2/p0_receipt_queue_and_widget_order.test.mjs)（待运行）。
  4. **P1 #5 & #6 单一目录网页载体源、三模式复选对齐、多出口展示与目录驱动线路预测（`d601b21`）**：`AppSearchEngine.resolveCapturedWebCarriers` 严格从 `AppSearchCatalogData.ets` 导出浏览器与容器宿主清单，使仅选容器（卓易通/出境易）及目录浏览器均可正确生效网站规则与专用节点；`SmartRoutingRules.analyzeServiceDirectOverrides` 区分精确/后缀直连冲突并支持原子移除；`PresetCardStatusFormatter` 与 `SplitTunnelStore` 对齐 `ALLOW_LIST`/`BYPASS_LIST`/`ALL_APPS` 三模式勾选语义；`SplitTunnelTabView` 清晰展示同应用多出口拆解并修复 `quickShortcuts` 拼写；`LocalRoutePredictor` 彻底移除陈旧硬编码浏览器包名，修复 `BYPASS_LIST` 排除浏览器误判、隔离生效与草稿 `serviceDoc`，并绑定 `@Watch('onRouteContextChanged')` 清空过期预测。已补 [`p1_scope_multiegress_and_catalog_predictor.test.mjs`](../tests/stage2/p1_scope_multiegress_and_catalog_predictor.test.mjs)（待运行）。
  5. **P1 #7 & #8 Clash 策略组优先级、双存储回滚校验、订阅预览复核、备份容器/节点基线与精扫、测速槽位/新失败覆盖与三语闭环（`73448db`）**：`AirportSubscriptionParser` 严格保证已定义 `proxy-groups`（含同名 `PROXY`）优先于内置 `PROXY` 关键字（`relay` 必拒、可重映射组严守映射、与 `DIRECT`/`REJECT`/`PASS` 重名保守跳过并告警）；`ProfileStore.rollbackTransactionCheckpointDetailed` 逐项校验 `SecureCredentialVault` 删/写与元数据落盘，并在 `Index.ets` 如实提示部分回滚失败；订阅刷新预览绑定 `previewToken`/`profileIdsSnapshotHash`/`diffSignature`，在停会话前后双向复核防串写；`EncryptedBackupService` 修正 `resolveServiceDisplayName`、将容器偏好/手动预设/本机节点 IDs 纳入 `liveBaselineHash` 与冲突清单，并使 `disable_exception` 仅精准移除该例外自动加入的范围项与无人引用的服务；`BatchLatencyTestCoordinator.runSingle` 修复取消竞态下的全局信号量槽位泄漏；`ProfileStore.evaluateLatencyDisplayState` 按时间确保更新的 TCP/通道失败不再被旧成功掩盖并同步接线至 `ProfilesTabView` 与 `Index`；`LocaleManager` 补齐 26 项三语键（3 语言 219 键与 4 语言 `string.json` 100% 对齐，英文零非自称汉字）并接线至配置/设置/分流页。已补 [`p1_clash_rollback_latency_and_i18n.test.mjs`](../tests/stage2/p1_clash_rollback_latency_and_i18n.test.mjs)（待运行）。
  6. **深层全仓 Python 静态审计与修正（`eb32be1`）**：全仓正则/词法感知扫描 87 个 `.ets`（95 个类/组件、337 个接口、219 项三语键、全部对象字面量与成员调用实参数），捕获并修复 `ConnectionController.ets:2974` 调用 0 参 `TelemetryMetrics.recordReconnectAttempt()` 误传 2 参的 DevEco 26 必现编译错，同步补齐 Batch 4 测试的 `ProfileStore` 传递转译依赖与规范节点夹具，并修正 Batch 5 测试中 `EN_BUNDLE` 两个语言自称键豁免；复查全仓静态审计错误归零（0 错）。
- **晚间统一编译、自动化与真机验收清单（以上 6 批均未执行，留待晚间）**：
  - [ ] 运行全量自动化门禁与回归：`python3 scripts/verify_stage1.py`、`python3 scripts/verify_stage2.py`（现含 41 份 Stage 2 回归及冻结 Round 3/4/7 复现）、`node --test tests/stage2/*.test.mjs`、`go test -race ./...`（如触及 Go 核心）。
  - [ ] 本机 DevEco Studio 26（API 26 / SDK 26.0.0.105）Debug & Release 无签名构建（核验上述静态类型、接口字段与调用实参修复零编译报错）。
  - [ ] 真机核验：删除/更新专用节点对 Google TV + Play + YouTube 的影响预览与原子清理；扩展回执门禁下的断流恢复与队列满拒绝；后台卡片最新快照与断连后防乱序回写；仅选容器/目录浏览器网页分流与三模式勾选；`BYPASS_LIST` 排除浏览器与多出口线路预测；Clash 自定义 `PROXY` 组、订阅停会话前后预览失效、备份容器漂移与精准停用、新 TCP 失败覆盖旧测速成功及简/繁/英全界面切换。
- **本轮静态复核 7 项 P0/P1 生产代码深度修复（基于 `31a5fd3`，共 6 批功能修复 + 1 批深层静态审计修正；按指令本轮仅做开发、编写回归与纯 Python 静态复核，未运行任何编译、自动测试、HDC 或真机操作）**：
  1. **P0 #1 编译导入补全、统一规范 `lastCommandReceipts` 与 UI 单写者命令队列（`889b7b2`）**：在 [`PresetCardStatusFormatter.ets`](../app/entry/src/main/ets/core/PresetCardStatusFormatter.ets) 补齐 `SplitTunnelMode` 导入、[`Index.ets`](../app/entry/src/main/ets/pages/Index.ets) 补齐 `StabilityTelemetrySnapshot` 导入；以 `lastCommandReceipts`（上限 32）作为跨进程唯一规范回执字段（[`ProbeModels.ets`](../app/entry/src/main/ets/common/ProbeModels.ets) + [`RuntimeCommandQueue.ets`](../app/entry/src/main/ets/common/RuntimeCommandQueue.ets) `extractReceiptsFromSnapshot` 只读兼容历史 `recentCommandReceipts`，[`ProbeBridge.ets`](../app/entry/src/main/ets/common/ProbeBridge.ets) `loadExtensionSnapshot` 归一，[`LinkFlowVpnExtensionAbility.ets`](../app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets) `buildBaseSnapshot`/`buildDestroyedSnapshot` 持久化，[`ConnectionController.ets`](../app/entry/src/main/ets/core/ConnectionController.ets) `findReceiptInSnapshot` 匹配）；移除扩展侧对 `ui_runtime_cmd_queue.json` 的并发回写（`pruneHandledCriticalCommands`），改为 UI 单写者基于持久化回执通过 `reclaimAckedCriticalCommandsFromUi` 安全回收，消除并发入队与清理交错丢命令风险。已重写 [`p0_receipt_queue_and_widget_order.test.mjs`](../tests/stage2/p0_receipt_queue_and_widget_order.test.mjs) 走真实扩展→序列化→桥接→控制器路径（待运行）。
  2. **P0 #2 重连实际路径闭环、受控释放与真撤权隔离、离线非重连干净失败与冷接回缺上下文提示（`76f0d4c`）**：[`Index.ets`](../app/entry/src/main/ets/pages/Index.ets) `handleToggleConnection` 将同步确认重连回调推迟到 `finally { this.isStoppingBusy = false }` 释放后按单次守卫与有效意愿触发（杜绝只断不开）；[`ConnectionController.ets`](../app/entry/src/main/ets/core/ConnectionController.ets) 引入 `controlledRebuildStopActive`/`Gen`/`ReqId` 与 `isMatchingControlledRebuildStop`，区分已登记受控预清停机（`STOP+NO_VPN`）与真实外部撤权/手停（手停/撤权/`AUTH_DENIED` 始终优先取消重建）；离线手连且关闭自动重连直接落 `FAILED (ERR_NETWORK_OFFLINE)` 不入死循环 `RETRYING`；冷启动重接缺少 `lastProfile`/`lastDnsPolicy`/`lastTunConfig` 时通过 `promptManualReconnectMissingContext` 明确落 `ACTION_REQUIRED (ERR_RECONNECT_CONTEXT_MISSING)` 提示手动连接。已新增并注册 [`p0_reconnect_paths_and_revocation.test.mjs`](../tests/stage2/p0_reconnect_paths_and_revocation.test.mjs)（待运行）。
  3. **P0 #3 首页与运行会话节点一致、导入不静默改选、三入口删/更新保护与无条件撤销清扫（`8d28e88`）**：[`ConnectionController.ets`](../app/entry/src/main/ets/core/ConnectionController.ets) 新增 `getActiveSessionExtraProfileIds()`；[`ProfileStore.ets`](../app/entry/src/main/ets/core/ProfileStore.ets) `commitCandidates` 在已有有效选中节点时不因新导入或去重仅剩 1 条静默切换选中项；[`Index.ets`](../app/entry/src/main/ets/pages/Index.ets) `refreshProfilesView` 在运行期锚定真实运行主节点（草稿选中异于运行主节点时分离标注），删单节点/删订阅/订阅更新三入口统一校验运行主节点与全部专用节点、无条件清理 `active`/`confirmed`/`preManualPresetSnapshot`/`applied` 快照并在变更时作废 `pendingSharedNodeConflict`，确认共享节点冲突前复核候选存在/解析/版本；[`SplitTunnelStore.ets`](../app/entry/src/main/ets/core/SplitTunnelStore.ets) 扩展 `hasAnyProfileReferences` 覆盖 `preManualPresetSnapshot`，且 `revertManualPresetChanges` 在落盘失败时保留撤销快照可供重试。已扩充 [`p0_node_cleanup_and_atomic_persist.test.mjs`](../tests/stage2/p0_node_cleanup_and_atomic_persist.test.mjs)（待运行）。
  4. **P0 #4 `VaultOpResult.ok` 严格校验、单删成员递增订阅修订、防误清更新预览与备份刷新重算（`ad86bde`）**：[`ProfileStore.ets`](../app/entry/src/main/ets/core/ProfileStore.ets) 全量替换对 `VaultOpResult` 对象的真值判断为显式 `.ok` 检查（覆盖 `rollbackTransactionCheckpointDetailed`、`commitCandidates`、`commitSubscriptionImport` 并新增 `deleteProfileDetailed`/`deleteSubscriptionSourceDetailed` 如实返回 `vaultCleanupOk`/`failedVaultSteps`/`partialRollbackFailure`），删除订阅下单个成员节点同步递增所属 `subscriptions[j].revision`；[`Index.ets`](../app/entry/src/main/ets/pages/Index.ets) 接线密钥库清理告警，并修复 `revalidatePendingSubscriptionRefresh` / `handleConfirmSubscriptionRefresh` 在 `previewToken` 不匹配时不再误清更新后的活跃预览；[`EncryptedBackupService.ets`](../app/entry/src/main/ets/core/EncryptedBackupService.ets) 保留不可变 `canonicalSourcePayload`，`refreshPreviewAgainstLiveConfig` 基于最新 `existingProfileIds` 重算 `cleanPayload` 与 `missingNodeBindings`（缺失源快照返回 `ERR_BACKUP_REPREVIEW_REQUIRED`），`applyRestoreWithResolutions` 写盘前增加最终门禁对残留缺失节点绑定返回 `ERR_BACKUP_UNRESOLVED_MISSING_NODE`。已新增并注册 [`p0_vault_sub_and_backup_refresh.test.mjs`](../tests/stage2/p0_vault_sub_and_backup_refresh.test.mjs)（待运行）。
  5. **P1 #5 `BYPASS_LIST` 多载体诚实评估、去除全量误导文案、手动代理主节点优先说明与线路预测禁回退草稿（`eb0a8c2`）**：[`AppSearchEngine.ets`](../app/entry/src/main/ets/core/AppSearchEngine.ets) `resolveCapturedWebCarriers` 在 `BYPASS_LIST` 下结合未被排除的目录浏览器与兼容容器计算真实载体并记录被排除项；[`SplitTunnelStore.ets`](../app/entry/src/main/ets/core/SplitTunnelStore.ets) 新增 `partial_web_carriers_excluded_in_bypass` 精确区分「部分浏览器被排除但仍有其他载体」与「全部载体均被排除」；[`SplitPlainLanguagePresenter.ets`](../app/entry/src/main/ets/core/SplitPlainLanguagePresenter.ets) 与 [`SplitTunnelTabView.ets`](../app/entry/src/main/ets/ui/SplitTunnelTabView.ets) 全面消除 `BYPASS_LIST` 中「全部 App 用 VPN」等误导文案、新增大白话路由优先级说明（明确手动代理域名走主节点、优先于单项应用/服务专用节点），引导先选网页载体而非要求全量；[`LocalRoutePredictor.ets`](../app/entry/src/main/ets/core/LocalRoutePredictor.ets) 与 [`Index.ets`](../app/entry/src/main/ets/pages/Index.ets) 禁止活动会话缺少主节点/规则快照时静默回退草稿（降级 `unavailable_unknown`/`active_snapshot_unavailable`），三语披露文案严格区分「本地规则推算 / 观察到总隧道流量 / 独立出口验证」。已扩充 [`p1_scope_multiegress_and_catalog_predictor.test.mjs`](../tests/stage2/p1_scope_multiegress_and_catalog_predictor.test.mjs)、[`plain_split_ux.test.mjs`](../tests/stage2/plain_split_ux.test.mjs) 与 [`overseas_routing_coverage.test.mjs`](../tests/stage2/overseas_routing_coverage.test.mjs)（待运行）。
  6. **P1 #6 & #7 Clash 结构化规则重映射与 >6 组展开、历史测速来源隔离、前台去重与预测记忆化、三语高频界面收口（`3255731`）**：[`AirportSubscriptionParser.ets`](../app/entry/src/main/ets/core/AirportSubscriptionParser.ets) 分离 200 条展示预览与 2000 条 `structuredRules` 结构化规则（超限透出 `truncatedStructuredRuleCount` 告警），`reconcileClashCompatibilityWithExisting` 直接消费结构化规则不再重解析截断/脱敏预览；[`ProfilesTabView.ets`](../app/entry/src/main/ets/ui/ProfilesTabView.ets) 增加 `> 6` 策略组折叠/展开切换；[`ProfileStore.ets`](../app/entry/src/main/ets/core/ProfileStore.ets) 分离 `lastVerifiedCheckedAtMs`/`lastLatencySource` 并为未知来源历史记录标注 `legacy_unverified`（`历史待复核`），界面分开展示实测与 TCP 时间；[`ConnectionController.ets`](../app/entry/src/main/ets/core/ConnectionController.ets) 新增 `syncOrReadStateForUi(fromPushHook)` 消除同次推送双 `syncStateFromRuntime()`，[`Index.ets`](../app/entry/src/main/ets/pages/Index.ets) 去重 `refreshWithOsCheck` 并按语义键记忆化规则包上下文与分流摘要，[`SplitTunnelTabView.ets`](../app/entry/src/main/ets/ui/SplitTunnelTabView.ets) `onRouteContextChanged()` 按语义键比对不再被常规流量心跳清空「会走哪条线路」结果；[`LocaleManager.ets`](../app/entry/src/main/ets/core/LocaleManager.ets) 三语扩展至 244 键完全对齐并接入分流/配置/设置/诊断页高频文案。已修复并扩充 [`p1_clash_rollback_latency_and_i18n.test.mjs`](../tests/stage2/p1_clash_rollback_latency_and_i18n.test.mjs)（待运行）。
  7. **深层纯 Python 全仓静态审计与修正（`bbc58ed`）**：全仓词法/语法感知审计 87 个 `.ets`、全部接口字面量与成员调用实参、`verify_stage2.py` 严格 ArkTS 规则、244 键三语与 4 语言 `string.json`、冻结 Round 3/4/5/7 兼容性，以及全部 15 份未执行 Stage 2 测试夹具——提前拦截并修复 [`SplitTunnelTabView.ets`](../app/entry/src/main/ets/ui/SplitTunnelTabView.ets) 漏导 `AppServiceNodeBinding` 的 DevEco 26 必现编译错，以及 9 份测试文件中的 `JsonStorageBackend.writeTextAtomic`/`deleteKey`、`LocaleManager.getBundle`、`AppSettingsStore.getSnapshot`、`SplitTunnelStore.hasPreManualPresetSnapshot`、`ConnectionStateMachine.confirmConnected`、`ActiveWidgetFormRegistry.addFormId`、`EncryptedBackupService.exportEncryptedBackup`/`applyRestoreWithResolutions` 与 `extractMethods` 桩对齐问题；复审全仓静态审计错误归零（0 错）。
- **晚间统一编译、自动化与真机验收清单（以上 7 批均未执行，严格区分“待执行验证”与“平台能力限制”）**：
  - **晚间待执行验证（未运行）**：
    - [ ] 全量自动化门禁与回归：`python3 scripts/verify_stage1.py`、`python3 scripts/verify_stage2.py`（现含 43 份 Stage 2 回归与冻结 Round 3/4/7 复现）、`node --test tests/stage2/*.test.mjs`、`go test -race ./...`（如触及 Go 核心）。
    - [ ] 本机 DevEco Studio 26（HarmonyOS 7.0 / API 26 / SDK 26.0.0.105）Debug & Release 无签名构建（核验 `PresetCardStatusFormatter`、`Index`、`SplitTunnelTabView`、`ProbeModels`、`ProfileStore`、`EncryptedBackupService`、`AirportSubscriptionParser` 零编译报错）。
    - [ ] 真机交互与端到端复测：真实扩展 `lastCommandReceipts` 回执与并发队列回收、延迟/即时停机重连不误判撤权、离线关重连干净失败、冷启动缺上下文提示、运行期导入不切节点与删节点三入口保护、密钥库清理失败告警与订阅单删递增修订、备份删除节点后刷新重算与阻断、`BYPASS_LIST` 排除华为浏览器仍有其他浏览器载体、Clash >200 规则与 >6 策略组重映射、历史延迟复核标记、流量心跳不清空「会走哪条线路」结果，以及三语切换与 10 轮切网 / 2h / 8h 拔线对照。
  - **HarmonyOS API 26 平台能力限制（属公开系统边界，不构成可静默绕过的代码缺陷）**：
    - 普通第三方应用无全机已安装应用列表枚举权限，按需 `canOpenLink` 仅能检测公开声明且上限受控的打开入口（无入口/查询受限不能判定未安装，亦不能由 `canOpenLink(HTTPS)` 证明具体浏览器身份）。
    - 共享兼容容器（出境易/卓易通）内若存在独立隔离进程或非宿主归属子应用，普通应用级 `trustedApplications` 无法在未逐一真机实测前承诺全部子应用出口一致。
    - 仅凭隧道总收发字节增长无法独立证明远端出口节点归属（必须显式标注「已观察到流量，出口未确认」）。
    - HarmonyOS SDK 26.0.0.105 实况窗场景枚举不含 VPN 专项场景，按平台规范保持降级至标准通知栏卡片与 FormKit 桌面卡片。

## 交付与真机验收

1. 每批用生产逻辑和可控时钟做行为测试，跑现有 stage1、stage2 校验和相关 Node 用例。改动网络核心时运行 Go 回归与竞态测试。按[客户端构建手册](client-v1-build-and-verification.md)与[无签名构建与升级手册](unsigned-hap-build-and-upgrade.md)做 API 26 无签名构建，明确工具缺失和未经验证项。
2. 参考[状态复测](../tests/stage2/2026-12-19-state-routing/README.md)与[宿主实测](../tests/stage2/2026-12-19-host-routing/README.md)。先准备脚本与脱敏模板。真机测试另行安排，区分模拟结果、规则已应用、实际入隧道与最终出口证据。
3. 按[稳定性验收](stability-acceptance.md)与 [`ten_round_switch_template.json`](../tests/stage2/templates/ten_round_switch_template.json) 做 10 轮切网。每轮在相同冷却时间记录文件描述符、活动流、恢复级别和首请求耗时。断开后核对释放，持续增长时保留复现条件。不同版本历史数值仅作参考。
4. 同机、同节点、同网络、同应用范围，按 [`unplugged_2h_8h_power_template.json`](../tests/stage2/templates/unplugged_2h_8h_power_template.json) 交错比较无 VPN、LinkFlow 普通档、低功耗档和 ClashBox。先做 2 小时筛查，再每组至少 3 次 8 小时拔线锁屏。唤醒后先从受管应用发出非缓存请求，再打开客户端。记录首请求、人工重连、温度、电量百分点和每小时消耗。无采样区间标为未知。长测前不宣称省电或保活领先。
5. 仅提交必要源码、测试和公开文档。禁止写入真实地址、节点凭据、订阅链接、设备标识、证书、签名配置、密钥或原始日志。保留原始历史证据，不覆盖其他人的在途修改。
