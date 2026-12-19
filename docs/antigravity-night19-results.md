# LinkFlow HarmonyOS 夜间开发结果记录（linkflow-antigravity-night19）

## 集成复核与待验收范围

下方各批次的计数和环境限制记录的是当时的结果。独立复核时发现两处订阅预览编译错误，已改用与 ProfileStore 一致的 REALITY 字段。另补了四类回归检查。

- 节点切换超时后，即使在清理期间取消，也要恢复原选择。用户已手选其他节点时保留新选择。
- 仅策略组变更或清空时，写盘失败保留预览并允许重试。节点已保存而策略组保存失败时，单独提示需要重试的部分。
- 仅在双栈创建错误明确说明不支持 IPv6 或地址族时报告设备不支持。参数错误保留原分类。
- 用 sing-box 1.14.9 在本地解析并构造实例，发现原有 Shadowsocks 2022 的合成用例长度不符。已添加导入和启动前的格式检查、合法样例和错误用例。39 份合成配置经核心解析和构造成功，包括嵌套策略组、应用专用节点、双栈及本地规则文件。未启动实例，无法据此判断出口、流量或耗电。

本次夜间真机只覆盖 Claude 第 1–7 项版本。这里的修复与新增功能仍需在后续真机复验。优先复核空备用列表、回到前台时旧状态、异常断开、指定节点与策略组并存，以及关闭连接后的资源回收。在线规则源仍未接入。

## Antigravity 分批开发记录

> 基准：`develop ace6189f853627320dd8d0cd9210d05edf8f16bb` + Claude 第 1–7 项与稳定性基线（361 个暂存文件，保留原索引未做任何 git add/commit/reset/checkout）。
> 工具环境：Node.js `v24.14.1`（DevEco Studio 内置 `/Applications/DevEco-Studio.app/Contents/tools/node/bin/node`）、Python `3.9.6`；本机无 Go 工具链，未改 Go 代码也未跑 Go 测试；所有验证均为离线合成数据与本地测试，未接触 HDC、手机、真机 VPN、网络开关或外网。
> 说明：`python3 scripts/verify_stage2.py` 除第 6 节依赖历史 commit SHA（`e5fb8ab` / `8df66b7` / `0c74c49` / `b8c7a98` / `a4cf5f5` / `f9fa772`）的 6 条 `git diff <sha>` 检查因隔离临时仓无初始提交而报错外，其余静态规范、API 26 ArkTS 严苛检查、规则包、应用目录、C++/Go 头文件一致性、Round 3/4/7 归档复现与 47 个 Stage 2 套件均已通过。

---

## 第一批：第 7 项真机问题与自动换节点安全边界

### 已完成内容
1. **第 7 项真机开关问题与候选边界**（`NodeFailoverPolicy.ets`、`SettingsTabView.ets`、`Index.ets`、`LocaleManager.ets`）：
   - 新增 `NodeFailoverPolicy.evaluateSwitchEligibility` 与 `NodeFailoverSettingsStore.reconcileWithAvailableProfiles`；严格要求至少存在一个不同于当前主节点的可用备用节点方可开启自动切换。
   - `addCandidate(profileId, currentPrimaryProfileId)` 与 `Index.refreshNodeFailoverLists()` 禁止将当前主节点自选为自己的备用节点（`ERR_FAILOVER_CANNOT_ADD_CURRENT`）。
   - `SettingsTabView` 在无可用非主候选时禁用“自动换备用节点”开关，并在卡片内直接展示原因（简/繁/英）与直达入口（有其他节点时展开“添加备用节点”，无其他节点时提供“前往配置页添加节点”按钮），无需向上滚动。
   - 使用受控 revision key（`failoverSwitchSyncRev` / `failoverPinSyncRev`）驱动 `Toggle` 强制重建回正，解决 ArkUI 在开启被拒或落盘失败时控件长时间停留在选中态的问题。
   - 节点删除、仅剩主节点或移除最后一个有效备用节点时自动关闭并落盘，保持状态文字、开关控件和持久化一致；写入失败回滚内存并刷新控件；顶部 `settingsFeedbackText` 与卡片内 `failoverFeedbackText` 区分错误/警告与成功样式，不再将警告显示为绿色成功；补齐读屏与简/繁/英三语文案。
2. **源码风险 ①（切换取消穿透、作用域清理与回滚落盘失败）**（`ProfileSwitchCoordinator.ets`、`Index.ets`、`ConnectionController.ets`）：
   - 在 `ProfileSwitchOps` 增加 `isCancelled`、`getCancelReason`、`cleanupAttempt`，将取消检查贯穿 `disconnectCurrent`、`awaitDisconnectSettlement`、`selectProfile`、`connectProfile`、`awaitConnectSettlement` 及回滚每一步；防止用户断开、撤权、关闭自动切换、固定当前、手动选 C 或启动新会话后迟到回调启动 B、回连 A、覆盖 C 或误报成功。
   - 新增 `ConnectionController.stopSessionIfGenerationMatches(expectedCtrlGen, reason)`，清理仅作用于本次未完成的连接代次，不影响并发新会话 C。
   - `Index.handleSelectProfile` 允许用户手动选 C 立即抢占并取消进行中的自动切换。
   - B 失败且回滚 `selectProfile(A)` 落盘也失败时，返回 `rollbackSelectFailed: true` / `ERR_ROLLBACK_SELECT_PERSIST_FAILED` 与真实 `getSelectedProfileId()`，暂停自动切换并如实提示，不再误报已恢复 A。
3. **源码风险 ②（自动切换保持已生效会话上下文，不顺带套用待生效设置）**（`Index.ets`、`ConnectionController.ets`、`NodeFailoverPolicy.ets`）：
   - 会话在 `CONNECTED` 且拿到有效 `ActiveScopeReceipt` 时捕获不可变蓝图 `lastFailoverBlueprint`（含已生效范围指纹、`EffectiveSplitResolution`、应用专用节点 X、域名例外、DNS 策略、MTU、规则包/服务组版本，并在同会话进入 `ERR_RECOVERY_TERMINAL_L4` 时保留）。
   - 自动切换执行前通过 `verifyFailoverPreservedBlueprint` 逐项核实回执、范围、专用节点 X、DNS、MTU 与规则包版本；A→B 连接时仅使用已生效蓝图（保留 X，不套用已保存但未重连生效的 Y），切换后待生效改动仍保留“已修改，重连后生效”提示。
   - 无法核实时（如冷附着无回执、专用节点缺失、规则版本漂移、DNS 不一致）立即暂停自动切换并解释原因，不扩大接管、不改为全机、不静默回退直连。
4. **源码风险 ③（`LinkFlowVpnExtensionAbility.persistReceiptsSnapshotWhenNotRunning` 与旧会话防护）**（`LinkFlowVpnExtensionAbility.ets`）：
   - 当磁盘快照已处于 `ERROR` / `RETRYING` / `FAILED` / `ACTION_REQUIRED` / `DESTROYED` / `TEARDOWN_STARTED` / 核心已退出状态时，迟到的接受或拒绝回执仅更新回执与偏好字段，完整保留错误状态、错误码、核心退出标志、`rebuildMarker` 与终端时间戳，不再改写为 `CONNECTING` 或清掉错误。
   - 禁止旧代次扩展实例处理或拒绝更高代次队列命令，也禁止覆盖更高代次快照。
5. **源码风险 ④（会话上下文清理、桌面卡片与按选项恢复备份同步）**（`ConnectionController.ets`、`WidgetAndLiveViewAdapter.ets`、`LinkFlowFormAbility.ets`、`Index.ets`、`SettingsTabView.ets`）：
   - 在手停、安全重置、强停后冷启动 `NO_VPN`、系统撤权、授权拒绝和删节点后清理 `lastProfile` / `lastTunConfig` / `lastExtraOutbounds` / `lastDnsPolicy` 等保留上下文，防止空选择复活旧连接；受控重建（`clearDesire=false`）完整保留上下文。
   - 桌面卡片（UI 推送与 `LinkFlowFormAbility` 离线重建）在空选择时展示“选择节点”并动作收敛为 `open_app`，删节点与终止状态切换时立即强制刷新卡片。
   - 修复按选项恢复备份（`handleConfirmEncryptedRestore`）在 `CONNECTING`、`RETRYING`、`CONNECTED` 三种状态下实时读取控制器状态并同步 UI（含 `RETRYING` 因关闭自动重连收敛为 `FAILED` 的同步），并持续保留待生效重连提示（`pendingRestoreReconnectNotice`）。

### 第一批验证结果
- 新增回归 `tests/stage2/night19_batch1_failover_and_safety.test.mjs`：**11 / 11 通过**（先复现 10/10 失败，修复后 11/11 全过）。
- 全量测试 `node --test tests/stage1/*.test.mjs tests/stage2/*.test.mjs`：**501 / 501 通过**（0 失败、0 取消、0 跳过）。
- `python3 scripts/verify_stage1.py`：通过（24 个 JSON/JSON5、95 个 ArkTS 文件）。
- `python3 scripts/verify_stage2.py`：非历史 git-SHA 项全通过（仅 6 条无初始提交的历史 commit SHA diff 失败）。
- `git diff --check`：通过，无空白问题。

### 第一批需真机复测项
- 断开且备用列表为空（或仅剩当前主节点）进入设置页：确认“自动换备用节点”开关呈禁用态、卡片内直接可见“先添加一个备用节点”说明和入口、点击后开关不会卡在开启态。
- 模拟落盘失败或移除最后一个备用节点：确认开关立刻回正，状态文案、控件状态和重启后持久化三者一致，警告条不为绿色。
- 已连接时设置应用专用节点 X、保存待生效修改为 Y（不重连），触发自动换主节点后确认运行中仍走 X 且分流页仍提示 Y 待重连生效。
- 手停、强停后冷启动、系统撤权、删除最后/已选节点后观察桌面卡片与通知栏重连，确认空选择不会复活旧连接且桌面卡片转为“选择节点”。
- 在连接中、重试中、已连接状态按选项恢复备份（含关闭自动重连、改分流/MTU），确认状态同步且待生效提示保留。

### 第一批文件清单
- 修改已跟踪文件：
  - `app/entry/src/main/ets/core/LocaleManager.ets`
  - `app/entry/src/main/ets/core/NodeFailoverPolicy.ets`
  - `app/entry/src/main/ets/core/ProfileSwitchCoordinator.ets`
  - `app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets`
  - `app/entry/src/main/ets/core/ConnectionController.ets`
  - `app/entry/src/main/ets/core/WidgetAndLiveViewAdapter.ets`
  - `app/entry/src/main/ets/formability/LinkFlowFormAbility.ets`
  - `app/entry/src/main/ets/ui/SettingsTabView.ets`
  - `app/entry/src/main/ets/pages/Index.ets`
- 新增未跟踪文件：
  - `tests/stage2/night19_batch1_failover_and_safety.test.mjs`
  - `docs/antigravity-night19-results.md`

---

## 第二批：智能分流、保活与省电 + 第 1–6 项入口/取消/回滚核查

### 已完成内容
1. **锁屏旧快照、唤醒核对与低功耗准确性修正**（`ConnectionDiagnostics.ets`、`ConnectionController.ets`、`Index.ets`）：
   - `ConnectionDiagnostics.evaluateHealth` / `buildSnapshot` 新增 `snapshotStaleWhileScreenOff` 语义：锁屏期间超过 15 秒未刷新的旧快照返回 `IDLE_UNKNOWN / IDLE_NO_TRAFFIC`（`isFakeConnectionSuspected: false`、`shouldTriggerBoundedRecovery: false`），既不误判为断联/断流，也不按最新已验证数据展示。
   - `ConnectionController.getLayeredEvidence()` 在 `reattachVerificationPending` 期间不再消费未核对的旧指标、并将有效状态收敛为 `CONNECTING`；`getLatestTrafficRate()` 在锁屏或待核对且样本过期时将瞬时速率归零（保留累计字节与真实 `sampledAtMs`）；`evaluateAndNotifyPowerPolicy()` 仅依据新鲜速率样本判定活跃流量，避免休眠前残留速率阻止 `SCREEN_OFF_IDLE` 降档。
   - `ConnectionController.onPowerSampled()` 与 `Index.ets` 电源监听在检测到锁屏唤醒（`!wasScreenActive && isScreenActive && uiVisible`）时主动触发 `beginForegroundReverificationIfStale()` + `SYNC_METRICS` 与系统 VPN 复核，避免未触发 `onPageShow` 时继续展示过期数据。
2. **重复停止幂等与异步监听器/资源防泄漏**（`LinkFlowVpnExtensionAbility.ets`、`SystemProbeService.ets`）：
   - `LinkFlowVpnExtensionAbility.onDestroy()` 增加 `this.destroying` 幂等守卫，防止重复停止触发二次 `stopCore()` 或覆盖已写入的 `DESTROYED` / `FAILED` 快照。
   - `LinkFlowVpnExtensionAbility` 与 `SystemProbeService` 对 `commonEventManager.createSubscriber` 增加代次序号（`powerSubSeq` / `extSubSeq`）与 `disposed` 守卫，`SystemProbeService.dispose()` 显式清空 `onNetworkEventHook`，杜绝 `dispose()`/`onDestroy()` 后迟到异步回调泄漏订阅器。
   - 核实生产代码中无 `runningLock`、`backgroundTaskManager`、`reminderAgent` 与扩展侧 `setInterval` 轮询。
3. **第 6 项导出取消反馈可见性与第 1–6 项回滚核查**（`DiagnosticsLogView.ets`、`ProfileStore.ets`、`Index.ets`）：
   - `DiagnosticsLogView` 将导出结果横幅从 120 条日志底部提至筛选栏下方常驻可见区，取消态改用高对比度 `warnAmber / warnBg` 且默认保持紧凑不自动展开预览，确保取消保存反馈无需滚动即可看清。
   - `Index.exportDiagnosticsReport()` 与 `handleProfileFileImportRequest()` 补充 `try/catch` 异常兜底，防止底层异常导致按钮永久卡在 `saving` 或 `isReadingImportFile`。
   - 修复 `ProfileStore.toggleFavorite()` 与 `renameProfile()` 在存储写盘失败时未回滚内存字段的缺陷，并在 `Index.ets` 收藏失败时给出明确错误反馈。

### 第二批验证结果
- 新增回归 `tests/stage2/night19_batch2_routing_power_and_daily_audit.test.mjs`：**11 / 11 通过**（假时钟覆盖短时离线、快速 Wi-Fi↔蜂窝切网、L1→L2→L3 超时→L4 分级恢复、锁屏休眠/唤醒核对、重复停止、定时器/监听器/FD 释放计数、智能分流不变量与第 1–6 项入口/取消/回滚）。
- 全量测试 `node --test tests/stage1/*.test.mjs tests/stage2/*.test.mjs`：**512 / 512 通过**（0 失败、0 取消、0 跳过）。
- `python3 scripts/verify_stage1.py`：通过（24 个 JSON/JSON5、95 个 ArkTS 文件）。
- `python3 scripts/verify_stage2.py`：非历史 git-SHA 项全通过（仅 6 条无初始提交的历史 commit SHA diff 失败）。
- `git diff --check`：通过，无空白问题。

### 第二批需真机复测项
- 已连接且有流量时直接锁屏（不切出 App）静置 5 分钟后亮屏：确认不误报断流、不展示 5 分钟前瞬时速率、亮屏自动触发核对并恢复实时状态。
- 日志页超过一屏日志时点击“导出匿名诊断报告”并在系统保存器中取消：确认顶部立即出现高对比度琥珀色“已取消保存，没有写入任何文件”提示。
- 飞行模式短时离线再恢复、Wi-Fi 与 5G 快速切网、主动断开后再切网：确认离线零轮询、主动断开后绝不自动重连。

### 第二批增量文件清单
- 修改已跟踪文件：
  - `app/entry/src/main/ets/core/ConnectionDiagnostics.ets`
  - `app/entry/src/main/ets/core/ConnectionController.ets`
  - `app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets`
  - `app/entry/src/main/ets/services/SystemProbeService.ets`
  - `app/entry/src/main/ets/core/ProfileStore.ets`
  - `app/entry/src/main/ets/ui/DiagnosticsLogView.ets`
  - `app/entry/src/main/ets/pages/Index.ets`
- 新增未跟踪文件：
  - `tests/stage2/night19_batch2_routing_power_and_daily_audit.test.mjs`

---

## R1 补充验收（跨模块并发竞态 1–6）与第三批第 8 项（智能优选最快可用节点）

### 已完成内容
1. **R1-1（P0 受控换节点自取消与手动改选 C 竞态）**（`ConnectionController.ets`、`ProfileSwitchCoordinator.ets`、`Index.ets`）：
   - 新增 `ConnectionController.stopForControlledSwitch()`，并为 `stopSessionIfGenerationMatches(..., isControlledSwitchCleanup)` 与 `stopSessionInternal(..., markManualStop)` 明确区分内部受控停止与外部用户断开/撤权；受控停止不再将 `manuallyStoppedOrRevoked` 置为 `true`，彻底修复慢停路径（`STOPPING → DISCONNECTED`）触发 `syncRuntimeAndRefreshUi` 取消自身切换导致目标节点 B 启动 0 次的问题。
   - `Index.cleanupUnfinishedSwitchAttempt` 对失败/取消尝试的代次清理一律按受控尝试清理执行，避免 A→B 被手动选 C 抢占时 B 的清理误污染 `manuallyStoppedOrRevoked` 进而取消 C。
   - `Index.handleSelectProfile` 与 `ProfileSwitchCoordinator` 支持手动选 C 抢占进行中的自动切换、智能优选或另一节点的手动切换（含 `DISCONNECTING` 阶段等待停妥后再连 C）。
2. **R1-2（P0 核对中锁屏再亮屏、独立截止超时与同代 L3 45 秒重建移交）**（`ReattachVerificationCoordinator.ets`、`ConnectionController.ets`）：
   - `ReattachVerificationCoordinator` 在每次 `performRecheck` 在途期间挂载单定时器独立截止守卫（全程最多 1 个活跃定时器，兼容既有低功耗不变量），即便底层 Promise 永不返回也按 `maxDurationMs` 超时并拒绝迟到结果。
   - 修复 `ConnectionController.onVisibilityChanged` 先应用 `latestPower.isScreenActive` 再重启核对；修复 `onPowerSampled` 与 `beginForegroundReverificationIfStale` 在 `pending` 已被 `pauseForBackground` 暂停后重新武装唯一有界前台核对；核对进行中禁止 `maybeRequestMetricsSync` 每 1.5 秒重复发送 `SYNC_METRICS`。
   - 新增同代有效未过期 L3 `rebuildMarker`（45 秒窗口）移交：在 `reconcileIntoStateMachine` 与 `handleReattachVerifyTimeout` 均核验同代、未撤权且未过期后再移交 `RETRYING`，确保 18 秒才完成的 L3 重建不被 9.5 秒核对超时误清；对过期/不同代 `rebuildMarker` + `NO_VPN` 与真实 `STOP`/撤权均立即收敛至 `DISCONNECTED` 并清理上下文。
3. **R1-3（P0 同代已建立会话扩展回收 `ERR_CONFIG_MISSING` 与系统 `NO_VPN` 竞态）**（`SystemProbeService.ets`、`ConnectionController.ets`）：
   - `SystemProbeService.refreshSnapshotWithSystemCheck` 保留同代 `START` 会话的 `ERR_CONFIG_MISSING (-2002)` 错误快照，不再被 `NO_VPN` 改写为 `DESTROYED/IDLE` 吞掉单次重建；普通 `NO_VPN` 清理与真实撤权严格保持不变。
   - `ConnectionController` 追踪 `sessionEstablishedInCurrentCtrlGen`，仅在同代已建立会话、具备有效重连上下文、未手动停用/撤权且开启自动重连时触发有界单次恢复；首次启动失败、关闭自动重连、手停或无上下文均不重试。
4. **R1-4（P0/P1 自动切换候选移除、暂停原因保真、文案修正与 31+ 节点入口）**（`NodeFailoverPolicy.ets`、`SettingsTabView.ets`、`Index.ets`、`LocaleManager.ets`）：
   - 移除正在尝试的备用节点 B（即使仍有 C）时，在 `NodeFailoverPolicy.updateSettings` 与 `Index.applyNodeFailoverSave` 立即作废当前切换令牌并取消在途尝试，只清理本次尝试，拒绝迟到 `completeSwitch`。
   - `NodeFailoverPolicy` 保留显式 `pausedReason`（`PAUSED_NEED_REVIEW`），不再在后续 `evaluate()` 中被 `EXHAUSTED` 覆盖；修正 `describeLastSwitch` 在 `ERR_ROLLBACK_SELECT_PERSIST_FAILED` 时按真实选中节点提示而不再矛盾显示“原来的选择已保留”；修正 `CONNECTED + UNTESTED` 显示“待验证”文案（简/繁/英）而非“当前节点工作正常”。
   - 移除 `Index.refreshNodeFailoverLists` 的 `.slice(0, 30)` 截断，并在 `SettingsTabView` 增加候选搜索框与 20 条分页（“显示更多”），完整覆盖第 31 项及以后节点。
5. **R1-5（P0 `LinkFlowVpnExtensionAbility` 单次销毁所有权与延迟 Promise 释放竞态）**（`LinkFlowVpnExtensionAbility.ets`）：
   - 新增 `claimedDestroyConnections` 单次销毁所有权集合，覆盖 `finalizeDestroy`、`destroyAbandonedConnection`、MTU/核心启动失败以及 L3 `create()` 拒绝清理路径，确保每个 `VpnConnection` 最多 `destroy()` 一次、不漏销毁，且不以 `SUCCEEDED` 覆盖既有 `FAILED` 快照，也不跨代覆盖下一代会话快照。
6. **R1-6（P0 分级恢复真实枚举、`scheduled=false` 延后与拒绝区分、防提前结算及 L4 保护）**（`LinkFlowVpnExtensionAbility.ets`、`ConnectionController.ets`）：
   - 统一使用 `GradedRecoveryExecutor` 真实枚举 `RECOVERY_SCHEDULED` / `RECOVERY_IN_FLIGHT` / `OFFLINE_PAUSED` / `AWAITING_VERIFICATION`（同步修正第一批测试桩）。
   - `TRIGGER_GRADED_RECOVERY` 在 `scheduled=false` 时区分合并/延后/离线暂停（回执 `accepted`，不使控制器进入 `FAILED`）与终态/禁用/停用真拒绝（回执 `rejected`）。
   - `ConnectionController` 在扩展 `recoverySummary.episodeStage` 为 `RECOVERY_SCHEDULED`/`RECOVERY_IN_FLIGHT`/`OFFLINE_PAUSED` 时即使核心仍在运行并返回 `ACTIVE` 快照，也保持 `RETRYING` 且绝不提前调用 `recordRecoveryCompleted`。
   - `captureAndPersistCoreMetrics` 在 L4 `TERMINAL_FAILURE` 时转入保护路径，绝不用 `SYNC_METRICS` 的 `ACTIVE` 覆盖 L4 终态错误或刷新失败时间戳导致重复计断线。
7. **第三批第 8 项：智能优选最快可用节点**（`SmartNodeSelector.ets`、`ProfileStore.ets`、`AppSettingsStore.ets`、`LocaleManager.ets`、`ProfilesTabView.ets`、`SettingsTabView.ets`、`Index.ets`）：
   - 实现 `SmartNodeSelector` 与 `SmartNodeSelectionCoordinator`：严格区分新鲜端到端可信记录（优先）与仅 TCP 端口可达（`endToEndVerified: false`，明确标示未端到端核验），分开统计超时、过期与失败；限并发（≤3，复用 `BatchLatencyTestCoordinator`）、3 秒防抖、可随时取消，绝不覆盖用户固定节点或应用专用节点绑定。
   - 新增用户主动“智能优选 / 取消优选”配置页入口，以及设置页默认关闭的“手动连接前自动优选最快可用节点” opt-in 开关（带 revision key 回滚与简/繁/英三语）。

### R1 与第 8 项验证结果
- 新增回归 `tests/stage2/night19_f8_smart_fastest_node.test.mjs`：**4 / 4 通过**。
- 新增回归 `tests/stage2/night19_r1_cross_module_races.test.mjs`：**8 / 8 通过**（先 TDD 复现 7/7 失败，修复后 8/8 全通过，覆盖慢停、回滚、手动 C 抢占、锁屏亮屏双顺序、挂起 Promise 超时、18s L3 移交与过期/错代/撤权终止、系统回收 `ERR_CONFIG_MISSING` 全链路、候选移除与 31+ 节点、deferred Promise 单次销毁、真实分级恢复队列与 L4 保护）。
- 全量测试 `node --test tests/stage1/*.test.mjs tests/stage2/*.test.mjs`：**524 / 524 通过**（0 失败、0 取消、0 跳过）。
- `python3 scripts/verify_stage1.py`：通过（24 个 JSON/JSON5、96 个 ArkTS 文件）。
- `python3 scripts/verify_stage2.py`：非历史 git-SHA 项全通过（仅 6 条无初始提交的历史 commit SHA diff 失败）。
- `git diff --check`：通过，无空白问题。

### R1 与第 8 项需真机复测项
- 已连接状态手动切换节点、触发自动切换与智能优选：确认旧会话慢停时不会自取消，且在中途手动改选 C 或点击安全断开时能立刻中止 B 并按预期收敛。
- 连接后锁屏静置再亮屏（分别测试直接亮屏与退后台切回）：确认不会卡在“正在核对连接”，后台零唤醒；网络异常进入 L3 隧道重建时亮屏不误清正在恢复的会话。
- 拥有 35+ 节点时进入设置页备用节点卡片：验证搜索框与“显示更多”分页可选第 31+ 节点；在配置页点击“智能优选”并测试中途“取消优选”。

### R1 与第 8 项增量文件清单
- 修改已跟踪文件：
  - `app/entry/src/main/ets/core/AppSettingsStore.ets`
  - `app/entry/src/main/ets/core/ConnectionController.ets`
  - `app/entry/src/main/ets/core/LocaleManager.ets`
  - `app/entry/src/main/ets/core/NodeFailoverPolicy.ets`
  - `app/entry/src/main/ets/core/ProfileStore.ets`
  - `app/entry/src/main/ets/core/ProfileSwitchCoordinator.ets`
  - `app/entry/src/main/ets/core/ReattachVerificationCoordinator.ets`
  - `app/entry/src/main/ets/services/SystemProbeService.ets`
  - `app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets`
  - `app/entry/src/main/ets/ui/ProfilesTabView.ets`
  - `app/entry/src/main/ets/ui/SettingsTabView.ets`
  - `app/entry/src/main/ets/pages/Index.ets`
- 新增未跟踪文件：
  - `app/entry/src/main/ets/core/SmartNodeSelector.ets`
  - `tests/stage2/night19_f8_smart_fastest_node.test.mjs`
  - `tests/stage2/night19_r1_cross_module_races.test.mjs`

---

## 第三批续：第 9–11 项（规则库独立更新、可选 IPv6 双栈、Clash 策略组兼容）

### 已完成内容
1. **第 9 项：分流规则库独立更新**（`RulePackManager.ets`、`RulePackUpdateCoordinator.ets`、`RulePackImportFileService.ets`、`SplitTunnelTabView.ets`、`Index.ets`、`LocaleManager.ets`）：
   - 复用 `RulePackManager`，补强 `rollbackToPrevious()` 写盘/复检失败校验（不再在写盘失败时误报成功）。
   - 新增纯核心模块 `RulePackUpdateCoordinator` 与零权限本地选择器服务 `RulePackImportFileService`（`DocumentViewPicker` + 4 MB 有界流式读取 + `finally` 关 FD，零网络请求）：支持 `.json` / `.lfrules` 本地规则包校验（格式 `linkflow-rule-pack-v1`、来源与非明文 `http://` 检查、清单 schema/PlainRuleSet v3、单文件及整包 SHA-256、字节大小一致性）。
   - 预览阶段绝不修改活动规则，完整展示版本变化（升级/同版本/降级警示）、国内域名后缀/精确域名/IPv4/IPv6/网站服务增减计数、被移除的已启用服务警告以及连接中需重连生效提示；用户显式确认后原子替换并归档旧版，支持一键回退；任意校验或写入失败保留原活动版本。
   - 明确将可信远程更新源留空（`RULE_PACK_TRUSTED_REMOTE_SOURCE_URL = ''`），界面如实告知“暂未配置可信在线规则更新源（留待后续接入），不会自动联网”，未编造地址、未起服、未自动联网。
2. **第 10 项：可选 IPv6 双栈（默认关闭）**（`AppSettingsStore.ets`、`ProfileConfigManager.ets`、`SystemProbeService.ets`、`LinkFlowVpnExtensionAbility.ets`、`ConnectionController.ets`、`SettingsTabView.ets`、`Index.ets`、`LocaleManager.ets`）：
   - 全链路默认关闭（`AppSettingsStore.ipv6DualStackEnabled = false`，`SystemProbeService` 探测会话固定 `acceptIpv6: false`，旧调用方默认 `false`），写盘失败自动回滚并用 `ipv6DualStackSyncRev` 回正开关，连接中切换给出“重连后生效”提示并在 `FailoverSessionBlueprint` 中冻结运行期 `acceptIpv6` 状态。
   - `ProfileConfigManager` 对齐 sing-box TUN 地址与 DNS 策略：默认关闭时仅配置 IPv4 地址并设置 `dns.strategy = 'ipv4_only'`（防止 AAAA 解析绕过纯 IPv4 隧道）；显式开启后配置 `['10.88.0.2/24', 'fd88:1088::2/126']` 与 `dns.strategy = 'prefer_ipv4'`，同时新增 `validateIpv6Alignment()` 校验 OS TUN 与 sing-box 一致性。
   - `LinkFlowVpnExtensionAbility` 在双栈 `VpnConnection.create()` 成功时写入 `appliedAcceptIpv6 = true` / `ipv6CoverageState = 'enabled_attached'`；设备或系统不支持拒绝时释放局部连接、写入 `ipv6CoverageState = 'unsupported_by_device'` 与 `ERR_IPV6_UNSUPPORTED`（`ConnectionController` 识别为不可自动重试终态），保留原配置和分流规则，绝不静默绕过规则或默认开启。
3. **第 11 项：Clash 策略组兼容**（`ClashProxyGroupManager.ets`、`ClashProxyGroupStore.ets`、`ProfileConfigManager.ets`、`ConnectionController.ets`、`ProfilesTabView.ets`、`Index.ets`、`LocaleManager.ets`）：
   - 完整解析 Clash YAML（块状与行内 flow-map）`proxy-groups:`，明确区分：
     - `select`：编译为真实 sing-box `selector` 出站，按稳定成员 ID（`profile:<profileId>` / `group:<groupId>`）持久化用户选择。
     - `url-test`：编译为真实 sing-box `urltest` 出站（仅保留 HTTPS 测速地址，省电下限间隔 `>= 300s`，容差 `[50, 500]ms`）。
     - `fallback`、`load-balance`、`relay`、`use:`（proxy-providers）、`filter:`（动态正则）、重名策略组及与内置关键字冲突组：明确列入 `unsupportedGroups` 并展示原因，绝不假装已导入，绝不自动回退直连。
   - 处理缺失成员、订阅内重名节点（告警并绑定首个稳定 `profileId`）、嵌套组 DAG 与自引用/多跳循环检测断边（断开后无可用代理节点则整组拒绝导入而非直连）、订阅刷新按稳定 ID 保留改名节点选择并在已选成员移除时发出漂移通知（仅切至首个有效代理成员，绝不自动切 `DIRECT`）、删节点/删订阅同步清理以及写盘失败回滚。
   - `ProfileConfigManager.buildSingBoxConfig(..., clashGroupPlan)` 真实编译嵌套 `selector` / `urltest` 与叶子节点出站并在 `validateConfigJson()` 中做成员存在性与无环校验；显式检测并展示与应用专用节点绑定的冲突，确保应用专用节点始终保持最高优先级，成员不可用时 fail-closed 拒绝启动。
   - 在 `ProfilesTabView` 新增可折叠“Clash 策略组”卡片（含 `select` 成员切换、主路由策略启用/切回单节点、不支持组清单与专用节点优先级说明），且完全不破坏历史归档测试的模块闭包（`daily_archived_suite_module_closure.test.mjs` 全通过）。

### 最终全量验证汇总（全部离线合成数据）
- 本轮新增测试套件（共 **+46 例**，基线 490 例 → 最终 **536 例**）：
  - `tests/stage2/night19_batch1_failover_and_safety.test.mjs`：**11 / 11 通过**
  - `tests/stage2/night19_batch2_routing_power_and_daily_audit.test.mjs`：**11 / 11 通过**
  - `tests/stage2/night19_r1_cross_module_races.test.mjs`：**8 / 8 通过**
  - `tests/stage2/night19_f8_smart_fastest_node.test.mjs`：**4 / 4 通过**
  - `tests/stage2/night19_f9_rule_pack_update.test.mjs`：**4 / 4 通过**
  - `tests/stage2/night19_f10_ipv6_dual_stack.test.mjs`：**4 / 4 通过**
  - `tests/stage2/night19_f11_clash_proxy_groups.test.mjs`：**4 / 4 通过**
- 全量测试 `node --test tests/stage1/*.test.mjs tests/stage2/*.test.mjs`：**536 / 536 通过**（168 suites，0 失败、0 取消、0 跳过，未削弱或跳过任何既有测试）。
- `python3 scripts/verify_stage1.py`：**通过**（24 个 JSON/JSON5、100 个 ArkTS 文件、资源、权限与安全卫生全部通过）。
- `python3 scripts/verify_stage2.py`：**除 6 条历史 commit SHA diff（无初始提交的隔离仓预期现象）外全部通过**（含 API 26 ArkTS 严苛规范、归档闭包、i18n 三语对齐与零 CJK 检查）。
- `git diff --check`：**通过**（无任何空白或行尾问题）。

### 未完成 / 环境限制说明（如实记录）
- **未执行真机验证与 DevEco 26 编译安装**：按隔离要求未操作 HDC、手机、真机 VPN、网络开关或安装 HAP；需在 DevEco Studio 26 编译并上真机复测下列场景。
- **未改动 Go 核心代码**：本机无 Go 工具链，所有改动均在 ArkTS/测试/文档层完成。
- **规则库在线可信更新源**：当前不存在官方签名更新源，已明确留空待接入并在 UI 如实说明。

### 第三批（第 9–11 项）需真机复测项
- **第 9 项**：在分流页导入合法本地 `.json`/`.lfrules` 规则包，核对差异预览、取消不改盘、确认后原子替换与一键回退；导入被篡改 SHA-256 或非法格式文件确认报错并保留旧版；已连接时替换规则确认不中断现有连接且重连后生效。
- **第 10 项**：确认设置页“可选 IPv6 双栈”默认关闭且默认隧道仍为纯 IPv4；手动开启后重连，在支持与不支持 IPv6 VPN 的真机/网络环境下分别核对 `enabled_attached` 或 `ERR_IPV6_UNSUPPORTED` 诚实提示，确认无静默绕过规则或自动重试死循环。
- **第 11 项**：导入包含 `select`、`url-test`、嵌套组、`fallback`、`load-balance`、缺失成员及循环引用的 Clash YAML（离线或测试订阅），验证配置页展示可执行组与不支持组清单、切换 `select` 成员重启后持久化、启用为主路由策略后连接正常路由且不覆盖已配置的应用专用节点。

### 全量文件清单（保留原 361 个暂存基线未做任何 git 写操作）
- 修改已跟踪文件（19 个，`AM`）：
  - `app/entry/src/main/ets/core/AppSettingsStore.ets`
  - `app/entry/src/main/ets/core/ConnectionController.ets`
  - `app/entry/src/main/ets/core/ConnectionDiagnostics.ets`
  - `app/entry/src/main/ets/core/LocaleManager.ets`
  - `app/entry/src/main/ets/core/NodeFailoverPolicy.ets`
  - `app/entry/src/main/ets/core/ProfileConfigManager.ets`
  - `app/entry/src/main/ets/core/ProfileStore.ets`
  - `app/entry/src/main/ets/core/ProfileSwitchCoordinator.ets`
  - `app/entry/src/main/ets/core/ReattachVerificationCoordinator.ets`
  - `app/entry/src/main/ets/core/RulePackManager.ets`
  - `app/entry/src/main/ets/core/WidgetAndLiveViewAdapter.ets`
  - `app/entry/src/main/ets/formability/LinkFlowFormAbility.ets`
  - `app/entry/src/main/ets/pages/Index.ets`
  - `app/entry/src/main/ets/services/SystemProbeService.ets`
  - `app/entry/src/main/ets/ui/DiagnosticsLogView.ets`
  - `app/entry/src/main/ets/ui/ProfilesTabView.ets`
  - `app/entry/src/main/ets/ui/SettingsTabView.ets`
  - `app/entry/src/main/ets/ui/SplitTunnelTabView.ets`
  - `app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets`
- 新增未跟踪文件（13 个，`??`）：
  - `app/entry/src/main/ets/core/ClashProxyGroupManager.ets`
  - `app/entry/src/main/ets/core/ClashProxyGroupStore.ets`
  - `app/entry/src/main/ets/core/RulePackUpdateCoordinator.ets`
  - `app/entry/src/main/ets/core/SmartNodeSelector.ets`
  - `app/entry/src/main/ets/services/RulePackImportFileService.ets`
  - `docs/antigravity-night19-results.md`
  - `tests/stage2/night19_batch1_failover_and_safety.test.mjs`
  - `tests/stage2/night19_batch2_routing_power_and_daily_audit.test.mjs`
  - `tests/stage2/night19_r1_cross_module_races.test.mjs`
  - `tests/stage2/night19_f8_smart_fastest_node.test.mjs`
  - `tests/stage2/night19_f9_rule_pack_update.test.mjs`
  - `tests/stage2/night19_f10_ipv6_dual_stack.test.mjs`
  - `tests/stage2/night19_f11_clash_proxy_groups.test.mjs`


---

## R2 验收返修（DevEco 26 编译阻断、P0 生产复现与数据一致性）

### 已完成修复明细
1. **R2-A（DevEco Studio 26.0.0 Release 16 处 ArkTS 编译阻断 + 源作用域隔离）**：
   - `LinkFlowVpnExtensionAbility.ets`：导入 `type { ConfigValidationResult }`，为 `mtuCheck`、`fallbackIpv6Check`、`ipv6Check` 显式声明强类型，消除 `arkts-no-untyped-obj-literals`；同时对 `ProfileConfigManager.ets`、`ReattachVerificationCoordinator.ets`、`Index.ets` 全量排查并消除了三元表达式无类型对象字面量。
   - `ProfilesTabView.ets`：拆分导入预览展开态（`clashGroupsExpanded`）与已保存策略组卡片展开态（`savedClashGroupsExpanded`），消除重复 `@State` 声明；修正扫码分支误用未定义 `res.text` 为 `rawText`，核对扫码、文件导入、粘贴预览、HTTPS 订阅拉取及取消/清空表单五条路径对 `pendingClashYamlRaw` 的准确写入与清空。
   - `SplitTunnelTabView.ets`：将全部不存在的 `accentCyan` / `accentTint` / `accentBorder` / `onAccentText` 替换为真实高对比深浅主题字段（`glowBlue` / `primaryBlue` / `activeBlueBg` / `borderSubtle` / `textOnAccent`），单测验证所有 UI 文件引用的 `palette()` 字段在深浅主题均 100% 存在。
   - `ProfileStore.ets` + `Index.ets`：`ProfileMutationResult` 真实返回本次创建/复用的 `sourceId` 与 `committedProfileIds`；本地 Clash 导入分配独立 `local_clash_<ts>_<seq>` 作用域，订阅导入/刷新使用真实 `res.sourceId` 并严格按 `StoredProfileMeta.sourceId === sourceId` 绑定策略组成员，保证同名节点双订阅隔离、本地导入不混入无关旧节点、清空策略组同步移除存储记录。

2. **R2-B（Clash 策略组 + 应用专用节点非折叠、切换/回滚一致性、显式 `url-test` 授权）**：
   - `ProfileConfigManager.ets` + `Index.ets`：启用主路由 Clash 策略组时，`resolveExtraOutboundsForSplit` 与 `buildSingBoxConfig` 不再将与保存单节点同 ID 的应用专用节点 A 折叠进 `'proxy'` / `'dns-remote'`，真实生成专用出站 `out-svc-A`、专用 DNS `dns-svc-A` 与对应路由/DNS 规则，其余流量走 Clash 组（如 `selector -> B`）；专用节点缺失时 fail-closed 拒绝启动。
   - `ClashProxyGroupManager.ets` + `ClashProxyGroupStore.ets` + `ProfilesTabView.ets` + `Index.ets`：`url-test`（含嵌套在 `select` 内）新增默认关闭的显式用户意愿开关 `allowUrlTestProbe`（默认 `false`），未授权时拒绝启用并返回 `ERR_CLASH_URLTEST_OPT_IN_REQUIRED`，关闭时自动撤销含 `url-test` 的已启用主路由组，绝不私自联网或引入后台探测。
   - `Index.ets`：启用 Clash 策略组后，单节点切换、单节点自动换备用节点、单节点智能优选与连接前自动优选均显式暂停并提示，首页与配置页如实显示运行中的策略组及与连接前自动优选的共存提示（“连接前单节点优选已暂停（以策略组为准）”），避免界面显示组实际运行单节点或反之。

3. **R2-C（`RulePackManager` 分版本原子暂存、单指针提交、断电恢复与运行期路径隔离）**：
   - `RulePackManager.ets` 升级为不可变分代槽位（`rules_v<gen>_manifest.json` / `cn_domains.json` / `cn_ip.json` / `service_groups.json`）+ 单文件原子指针（`rules_pack_pointer_v1.json`）：
     - 更新前校验当前活动槽位备份完整性（失败返回 `ERR_RULE_BACKUP_UNVERIFIED`）；写入全部 4 个暂存文件并从存储回读复检整套 SHA-256 与结构通过后，再通过单次指针写盘发布；任何一步写盘或复检失败均清理暂存槽位并完整保留旧版，绝不再调用 `rollbackToPrevious()` 伪造 `ok: true`。
     - 回退通过单次原子指针翻转完成，写盘或复检失败时内存与磁盘均保持 100% 一致的当前版本（彻底消除 A→B 回退失败后清单/域名 A 与 IP B 混版）。
     - 运行中连接通过不可变分代路径（`rules_v<gen>_cn_domains.json` / `rules_v<gen>_cn_ip.json`）及 `pinnedSessionGens` 隔离保护，热更新或多次更新不覆盖运行中 sing-box 引用的规则文件；冷启动自动清理断电残留孤儿暂存槽位，并兼容旧扁平文件平滑迁移与损坏自愈。

4. **R2-D（`ReattachVerificationCoordinator` 每代核对隔离）**：
   - 将每次核对封装为独立 `VerificationRun`（自有 `runId`、`timerId`、`deadlineTimerId`、`inFlight`、`active` 与 `handlers`），旧 `performRecheck` 迟到返回或旧超时回调仅清理自身 `run` 的状态与计时器，绝不再清掉新核对的 `deadlineTimerId` 或改写新核对 `inFlight`，覆盖锁屏/亮屏与多次重入，到期后归零计时器且无泄漏。

5. **R2-E（双栈 IPv6 错误分类保真与共享单次销毁所有权）**：
   - `LinkFlowVpnExtensionAbility.ets`：新增 `isConfirmedIpv6UnsupportedError`，仅当开启双栈且存在明确 IPv6/地址族不支持证据时才标为 `ERR_IPV6_UNSUPPORTED` / `unsupported_by_device`；不再把 `2200002`（VPN 服务暂不可用）、`2200003`、`2203001`（撤权）或 `2203002`（其他 VPN 占用）误判为不支持 IPv6，保留真实错误码、退出状态与控制器对 `2200002` 的可重试性；同时修正 `buildBaseSnapshot` 在 `ERROR` 态覆盖 `unsupported_by_device` 的问题。
   - 以有界 `destroyClaims` Map（`MAX_SETTLED_DESTROY_CLAIMS = 8`，避免强引用集合随重连/L3 无限增长）与 `destroyConnectionOnce` 共享单次 `conn.destroy()` Promise：`create()` 异常、MTU/IPv6 校验失败、`startCore` 失败、L3 重建、`destroyAbandonedConnection` 与 `onDestroy()->finalizeDestroy()` 并发竞争同一句柄时仅调用一次 `destroy()` 并共享同一终态结果，彻底解决清理期间 `onDestroy` 卡死在 `TEARDOWN_STARTED`、MTU/IPv6 分支吞销毁错误及缺少 await 后代际校验的问题。

6. **R2-F（智能优选取消令牌贯穿切换、固定/离页取消与运行蓝图 X 保真）**：
   - `Index.ets`：`ActiveSwitchExecution.kind` 区分 `'manual' | 'failover' | 'smart_pick'`；`handleSmartPickFastestNode` 将 `smartPickRunning` 与取消令牌延续至切换完成，离页（底部标签/返回键）、开启“固定当前节点”、手动改选、断开/撤权或启用策略组均立即取消进行中的 `smart_pick`；停旧后与提交前再次复核固定/取消状态；连接态自动策略严格沿用已校验运行蓝图（专用节点 X、生效范围、DNS、MTU、IPv6），无可靠回执则暂停，绝不顺带套用待生效草稿 Y 或误报“已保留专用绑定”。

7. **R2-G（切换中移候选选择恢复与仅策略组变更订阅刷新）**：
   - `ProfileSwitchCoordinator.ets` + `Index.ets`：活跃切换与 L4 空闲切备用路径均记录 `wroteTargetSelection`，当 B 已进入 `CONNECTING` 后被移除（`candidate_removed`）或取消时，仅在当前持久化选择仍为本次写入的 B（未发生用户改选 C）时恢复原主节点 A 的选择，绝不自动重连、绝不覆盖 C；若恢复 A 写盘失败则返回 `ERR_CANCEL_RESTORE_SELECT_FAILED` / `rollbackSelectFailed: true` 并暂停自动切换、按真实当前选择提示。
   - `ClashProxyGroupManager.ets` + `Index.ets` + `ProfilesTabView.ets`：手动与前台自动订阅刷新在节点零增删改时同样计算 `ClashGroupRefreshDiff`，仅策略组变更或全部清空均进入刷新预览；若将移除当前已启用的主路由策略组，预览显式高危告警，确认时先安全停止运行中会话再同步清空并切回单节点模式，避免悄悄变更出口。

### R2 全量验证结果（全部离线合成数据）
- 新增 R2 生产调用链验收测试：`tests/stage2/night19_r2_rework_acceptance.test.mjs`（**12 / 12 通过**，8 suites）。
- 全量测试 `node --test tests/stage1/*.test.mjs tests/stage2/*.test.mjs`：**548 / 548 通过**（176 suites，0 失败、0 取消、0 跳过；基线 490 → R1/Batch3 536 → R2 **548**）。
- `python3 scripts/verify_stage1.py`：**通过**（24 JSON/JSON5、100 ArkTS、资源/权限/安全卫生全通过）。
- `python3 scripts/verify_stage2.py`：**除隔离仓无初始提交导致的 6 条预期历史 SHA 检查外，其余全部通过**（含 Round 4 `recovery-integration.mjs --check`、归档模块闭包、API 26 ArkTS 规范、三语对齐）。
- `git diff --check`：**通过**。

### R2 实际限制（如实说明）
- 本轮未在当前环境执行 DevEco Studio 26 实机编译与真机安装（将由用户独立复编与真机复测）；已对全部修改及新增的 24 个 `.ets` 文件完成严格 ArkTS 静态自检（无重复 `@State`、无三元未类型化对象字面量、无不存在的 `ThemePalette` 或接口字段、无 `Record<>`/`any`/`unknown`/解构/展开语法）。
- 所有网络、订阅刷新、VPN 扩展及假时钟时序均由离线合成数据与真实生产模块方法验证，未访问真实节点、外部接口或设备。

### 更新后的新增未跟踪文件清单（14 个，`??`；19 个 `AM` 不变）
- 在原 13 个未跟踪文件基础上新增：
  - `tests/stage2/night19_r2_rework_acceptance.test.mjs`
