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
- **P2（本批次）**：PBKDF2-SHA256 + AES-256-GCM 加密备份恢复（默认排除凭据/URL/密钥）、响应式断点与多形态能力矩阵、无签名 API 26 构建升级手册、10 轮切网与 2h/8h 四组拔线对照模板。
- **明确待本机与真机验证项**：
  - [ ] 本机 DevEco Studio 26 API 26 无签名 Debug / Release HAP 编译（云端环境无 DevEco SDK / `hvigorw` / `ohpm`）。
  - [ ] `@kit.CryptoArchitectureKit` 实机加解密、多语言系统切换、桌面卡片/实况窗真机渲染、折叠屏/平板/横屏/1.5x 大字真机视觉。
  - [ ] 容器宿主与 9 项重点应用实机四层路径核对（规则生效 / 入隧道 / 实际出口）。
  - [ ] 10 轮连续切网资源回落与 2 小时筛查 + 8 小时四组拔线锁屏对照（未实测前不做省电或保活领先结论）。

## 交付与真机验收

1. 每批用生产逻辑和可控时钟做行为测试，跑现有 stage1、stage2 校验和相关 Node 用例。改动网络核心时运行 Go 回归与竞态测试。按[客户端构建手册](client-v1-build-and-verification.md)与[无签名构建与升级手册](unsigned-hap-build-and-upgrade.md)做 API 26 无签名构建，明确工具缺失和未经验证项。
2. 参考[状态复测](../tests/stage2/2026-12-19-state-routing/README.md)与[宿主实测](../tests/stage2/2026-12-19-host-routing/README.md)。先准备脚本与脱敏模板。真机测试另行安排，区分模拟结果、规则已应用、实际入隧道与最终出口证据。
3. 按[稳定性验收](stability-acceptance.md)与 [`ten_round_switch_template.json`](../tests/stage2/templates/ten_round_switch_template.json) 做 10 轮切网。每轮在相同冷却时间记录文件描述符、活动流、恢复级别和首请求耗时。断开后核对释放，持续增长时保留复现条件。不同版本历史数值仅作参考。
4. 同机、同节点、同网络、同应用范围，按 [`unplugged_2h_8h_power_template.json`](../tests/stage2/templates/unplugged_2h_8h_power_template.json) 交错比较无 VPN、LinkFlow 普通档、低功耗档和 ClashBox。先做 2 小时筛查，再每组至少 3 次 8 小时拔线锁屏。唤醒后先从受管应用发出非缓存请求，再打开客户端。记录首请求、人工重连、温度、电量百分点和每小时消耗。无采样区间标为未知。长测前不宣称省电或保活领先。
5. 仅提交必要源码、测试和公开文档。禁止写入真实地址、节点凭据、订阅链接、设备标识、证书、签名配置、密钥或原始日志。保留原始历史证据，不覆盖其他人的在途修改。
