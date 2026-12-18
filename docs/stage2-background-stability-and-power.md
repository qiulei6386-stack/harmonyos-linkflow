# LinkFlow 在鸿蒙 7 上怎样保持连接、减少耗电

2026-12-18 · HarmonyOS 7.0 / API 26 · 面向普通第三方手机应用

**首要指标是整夜锁屏后，用户不打开 LinkFlow，其他应用的第一次真实请求能按预期路径完成。** 持续保住每一条闲置 TCP 连接并无必要。已有长时间传输则要重点防止误重置。对应用自己产生的唤醒、错误重试和内存回收分别计量。

本报告核对了华为开发文档、安装在本机的 DevEco Studio 26.0.0 Release 所带 API 26 SDK 声明、开源客户端、sing-box 上游，以及 [LinkFlow develop 的 4187eb3](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/4187eb359069796b254be54c5d271546ce1e1c25)。下文列出的代码行为来自静态检查，未在手机上实测阶段二的网络核心。旧的 [15 分钟探针记录](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/docs/stage1-device-test-report.md) 只证明当时进程和测试路由留存。

## 1. 普通应用可以走哪条路

华为的[企业办公 VPN 场景解决方案](https://developer.huawei.com/consumer/cn/doc/architecture-guides/officenetwork-0000002795541942/)有专门的 VPN 保活章节，使用三方 VPN 扩展。可直接借鉴的做法如下。

- **VPN 扩展持有会话。** TUN、sing-box、出站套接字、网络监听、转发表统计和有界恢复由 VPN 扩展负责。界面退到后台后，正常转发不依赖页面计时器。没有必要为此假设系统给应用特殊待遇。
- **界面负责授权、控制和展示。** 每次连接分配新的会话编号。状态变化时通过仅本应用可接收的机制通知界面，并保留带编号的脱敏快照。回前台先重新订阅、再对账。丢弃旧会话的迟到结果。只在连接阶段设置一次超时，完成即取消。华为示例中的 45 秒是示例值。
- **区分系统行为。** 上述方案描述了独立扩展在界面进程退出后继续工作的情况。[华为通用 VPN 指南](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/net-vpnextension/)同时将启动 VPN 的应用进程退出、VPN 服务进程销毁列为系统停止 VPN 的情形。不能把页面隐藏、应用冻结、启动进程退出、扩展销毁、用户强制停止混作同一事件。逐项验证，公开能力无法保证进程永远存活。用户主动断开、撤权或强制停止后应尊重用户选择。

### 通知、长时任务和保活

| 可用能力 | 适合 LinkFlow 的用法 |
| --- | --- |
| VPN 状态通知 | 展示真实状态、操作和最近有效统计。状态变化立即更新，稳定熄屏时停止纯装饰性刷新。卡片本身不能证明后台豁免或连通。 |
| 普通长时任务 | [华为列出的类型](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/continuous-task/)中没有通用 VPN 续命类别。DATA_TRANSFER 针对符合条件的实际上传下载，有进度与一致性检查。手机上的 TASK_KEEPING 涉及受限权限，不能作为普通应用默认能力。参见[华为网络会话说明](https://developer.huawei.com/consumer/cn/doc/harmonyOS-faqs/faqs-network-95/)。 |
| 普通网络请求 | 普通后台会话的限制不能直接套到 VPN 扩展。只保留协议或业务确实需要的保活，分别统计，不为点亮状态而持续访问外网。 |
| 系统级进程退出 | 扩展和启动方都已停止时，应用自身的定时器没有执行条件。下次合法进入时读取退出原因、核对状态，必要时明确提示重新连接。 |

没有找到能确认 FUNBOX 通知卡片具体实现的一手资料。也不需要推断微信、淘宝是否有特别待遇来决定这个架构。

## 2. 当前代码中最值得先改的地方

### 优先处理 · 避免同一次网络变化反复重置核心

[阶段一脱敏时序](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/tests/stage1/device_evidence.json)显示，关闭飞行模式后扩展分别在 08:37:34.792、.861 和 .941 收到蜂窝能力变化，跨度只有 **149 毫秒**。脱敏数据未保留网络 ID，不能据此断定三个回调完全相同。它提供了一个值得重放的事件序列。

[扩展监听](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets#L553-L587)将可用、能力变化和丢失事件传给核心。[Go 控制器](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/core/linkflow-singbox/pkg/engine/controller.go#L228-L250)算出了 `changed`，但只用它更新计数，仍向运行中的实例转发未变化事件。[后端](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/core/linkflow-singbox/pkg/engine/backend_singbox.go#L113-L128)会调用路由器重置并通知接口监听器。[接口监听器](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/core/linkflow-singbox/pkg/engine/backend_singbox.go#L365-L410)没有使用传入的网络 ID 选取接口，而是遍历可用接口。这和 [C++ 出站选择](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/cpp/net_protector.cpp#L76-L141)依据网络能力选网的结果可能不同。

要分清两条上游路径。锁定版本的 [Router.ResetNetwork](https://github.com/SagerNet/sing-box/blob/45705f2fd5aaece9b64ee55802b5ec04e658c6a0/route/router.go#L293-L302) 重置 HTTP 客户端、DNS 等状态。[接口变化回调](https://github.com/SagerNet/sing-box/blob/45705f2fd5aaece9b64ee55802b5ec04e658c6a0/route/network.go#L517-L564)在满足条件时会触发另一层 [NetworkManager.ResetNetwork](https://github.com/SagerNet/sing-box/blob/45705f2fd5aaece9b64ee55802b5ec04e658c6a0/route/network.go#L473-L501)，后者有关闭连接的代码。不能断言每次回调都断流，必须分别计数验证。

**改法。** 由扩展统一解析当前有效物理网络。使用 [NetworkKit 的网络能力](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-net-connection/)排除自身 VPN，并结合网络标识、接口、路由和 DNS 变化判断是否需要更新。合并重复回调，忽略旧网络迟到的丢失事件。无可用物理网立即暂停无效拨号。网络恢复时由单一执行者串行通知核心，尽量保留健康连接。判定逻辑必须允许同一网络标识下真实的路由或 DNS 变化。

**验收。** 重复相同能力事件不应触发额外重置。旧 Wi-Fi 的丢失通知晚于蜂窝可用时，不得把新连接置为离线。记录原始回调数、有效切换数、两类重置次数和请求失败数。

### 优先处理 · 把“重试中”接到真正的恢复动作

[页面](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/pages/Index.ets#L74-L117)创建并销毁连接控制器。[策略](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/core/ReconnectPolicy.ets#L208-L250)计算重试间隔，但在[网络恢复分支](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/core/ConnectionController.ets#L438-L478)中，`START_CONNECT` 只记录了恢复标记。[错误与回收分支](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/core/ConnectionController.ets#L508-L549)处理 `SCHEDULE_RETRY` 主要更新状态，当前控制器中未见用该间隔执行重连的完整调度路径。

**改法。** 扩展仍存活时，在扩展侧由一个执行者负责有界重试。每个会话最多一个待执行任务，执行前复核会话、网络、用户意图与授权。先恢复失效的出站连接，再处理核心异常，最后才在必要时重建 TUN。无网络就等网络事件，有明确不可恢复错误则提示用户。扩展已被回收时，另行验证系统允许的启动条件。不要假定后台能任意拉起服务。

**验收。** 用可控时钟模拟可恢复错误，断言真实重连函数调用次数，不能只检查枚举和重试次数。重复读取同一份错误快照不得耗尽重试额度。用户断开、撤权或建立新会话后，旧任务的调用次数应为零。

### 优先处理 · 把“已连接”与真实业务请求对上

[阶段二启动按钮](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/pages/Index.ets#L841-L861)目前传入空模板，[真实连接分支](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/core/ConnectionController.ets#L243-L254)会拒绝空配置。[非演练分支](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets#L366-L385)在核心启动后写入已连接，[控制器确认](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/core/ConnectionController.ets#L519-L534)则传入固定的验证标志。[分层诊断](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/core/ConnectionController.ets#L121-L151)的双向计数与端到端证据还是占位输入，[通知统计](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/core/ConnectionController.ets#L422-L435)也使用固定零值。因此现有入口还不能给出真实长测结论。

**改法。** 在本机接入用户明确授权的测试配置，凭据不入库、不进诊断。把核心就绪、双向转发和端到端验证分开。没有测量值时显示“待验证”或“暂无数据”。使用现有七态中的连接中状态配合验证提示，避免单凭进程启动显示业务已通。已验证过的会话空闲时标明最近验证时间，避免持续探测、频繁变色。

**验收。** [VPN API](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/js-apis-net-vpnextension/) 的 `protectProcessNet()` 使受保护进程的流量走物理网络。[扩展已调用该接口](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets#L218-L228)。在扩展里直接发一次普通 HTTP 请求，可能绕开了要验证的隧道。应让明确纳入隧道的另一个应用发起不可缓存的请求，结合核心转发计数和授权测试端的路径判定验证。日志只留符合预期与否、耗时、错误类别，无需存储真实地址。

### 随后优化 · 让电源策略真正作用在运行核心的进程

[页面可见性](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/pages/Index.ets#L96-L118)变化时，[控制器](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/core/ConnectionController.ets#L373-L393)把界面可见性传给了[需要屏幕状态的策略](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/core/ReconnectPolicy.ets#L289-L309)。切换到浏览器后用户可能正持续上网，此时手机仍亮屏。另一个问题是[界面进程调用本地库切换模式](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/core/ConnectionController.ets#L552-L559)，而真正的核心由[扩展进程启动](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets#L320-L331)。两个进程的本地库全局状态通常各自独立，不能假定前者会改变后者。

**改法。** 独立记录页面可见性、屏幕状态、系统省电模式和业务活动。由扩展接收或复核系统状态，在扩展内改变策略并返回生效值。可核对[系统公共事件](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/commoneventmanager-definitions/)里的屏幕、节电与热等级变化。恢复时重新读取当前值，避免依赖冻结期间必然收到事件。

| 场景 | 建议策略 |
| --- | --- |
| 页面可见 | 按需渲染统计。状态变化立即推送，只在可见且展示速率时进行限频采样。 |
| 切到其他应用，仍有流量 | 关闭 LinkFlow 页面刷新，维持转发性能。按负载和系统温度调节可选任务。 |
| 熄屏且空闲 | 不主动刷新装饰性计时与速率，不做可选测速，不用应用层定时请求维持在线。保留必要协议行为。 |
| 无物理网络 | 取消待执行拨号，等网络恢复。只合并执行一次与新网络相关的恢复操作。 |
| 省电模式或升温 | 优先削减可选探测、通知刷新、详细日志和重复计算，保护当前业务与用户断开操作。 |

### 随后优化 · 先量化唤醒、GC 和文件开销

1. **Go 内存策略。** [当前策略](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/core/linkflow-singbox/pkg/engine/runtime_tuning.go#L15-L51)把熄屏档设为最多 28 MiB、GOGC 25，还依次调用 `runtime.GC()` 和 `debug.FreeOSMemory()`。后者[本身会触发回收](https://pkg.go.dev/runtime/debug#FreeOSMemory)。[切档逻辑](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/core/linkflow-singbox/pkg/engine/controller.go#L271-L288)把上一次生效上限作为下一次输入，降到 28 后切回正常模式可能仍保持 28。建议保留独立的配置基准，分别验证正常 → 熄屏 → 正常、节电 → 正常。用同样负载比较取消双重强制回收前后的 GC 次数、CPU 时间、峰值内存和首包耗时。[Go 官方 GC 指南](https://go.dev/doc/gc-guide)解释了过低软上限带来的 CPU 代价。28 MiB 是候选值，尚无实测支持其最优。
2. **页面和日志。** [可见页面每 1.2 秒刷新](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/pages/Index.ets#L133-L180)，隐藏时已有停止逻辑。[事件已按进程分流](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/common/ProbeBridge.ets#L235-L255)，但新增一条仍读写整份对应文件，读取时合并三个流。建议状态变化驱动、增量读取、内存限长、批量落盘，关键错误和会话边界及时保存。[现有通知节流逻辑](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/core/NotificationCardFormatter.ets#L121-L145)值得保留，验证它收到的屏幕状态是否正确。
3. **核心自己的定时任务。** [sing-box URLTest 文档](https://sing-box.sagernet.org/configuration/outbound/urltest/)给出的缺省检测间隔为 3 分钟，空闲超时 30 分钟，仅涉及实际启用了该组的配置。不要把它当成当前项目一定产生的流量。固定选择与日常自动选择分组测，另外记录协议必要保活、规则刷新及业务流量。
4. **系统诊断。** [已有 HiAppEvent 订阅](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/app/entry/src/main/ets/entryability/EntryAbility.ets#L85-L116)将接收时间写成事件时间，并在消息中序列化整个参数对象。改为字段白名单，分别记录发生时间和接收时间。系统[应用终止事件](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/appkilled-guidelines/)需预先订阅，可能到下次启动才能收到。无该事件不能反推从未被终止。增加 [BATTERY_USAGE](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/hiappevent-watcher-battery-usage-event/) 读取本应用按小时的 CPU、Wi-Fi、蜂窝等耗电估算，系统每日零点汇总，适合归因，不能代替整机供电对照。

## 3. 开源项目的参考价值

- **ClashBox。** [公开源码中的检查逻辑](https://github.com/xiaobaigroup/ClashBox/blob/e036a6a3097192ff74987ce7306eea2a03d6a3ac/entry/src/main/ets/entryability/EntryAbility.ets#L464-L495)每秒检查一个本地通信状态，异常时有条件恢复核心和 VPN。该字段与[本地通信连接](https://github.com/xiaobaigroup/ClashBox/blob/e036a6a3097192ff74987ce7306eea2a03d6a3ac/proxy_core/src/main/ets/rpc/SocketProxyService.ets#L362-L379)相关。[问题 #158](https://github.com/xiaobaigroup/ClashBox/issues/158)记录过进程和网卡都在但业务断流的个例。建议学习故障恢复，不照搬一秒一次的计时器。公开版本与用户手上的版本可能不同。
- **singbox_harmony。** [扩展实现](https://github.com/bigbearcool/singbox_harmony/blob/415e56ba1d3987b6a1957b968c25d6d21b441ce5/entry/src/main/ets/vpn/SingboxVpnAbility.ets#L63-L132)可参考合并网络回调、保留连接意图和减少重复写盘。[项目说明](https://github.com/bigbearcool/singbox_harmony/blob/415e56ba1d3987b6a1957b968c25d6d21b441ce5/README.md#L185-L188)也保留了长期待机的验证边界。
- **TunBox。** [恢复策略](https://github.com/xiaoli8571/TunBox/blob/2e4cb52ca122725ac7d28925d42272b1c032339f/TunBox_HarmonyOS/entry/src/main/ets/commons/services/VpnRecoveryPolicy.ets#L136-L164)可参考分层恢复与有限次重试。TunBox 与用户提到的 FUNBOX 不作同一产品处理。

## 4. 下一轮真机实验

先核对[阶段二构建边界](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/docs/stage2-architecture-and-toolchain.md)。完成真实 ARM64 核心加载和授权路径验证后，再按[现有验收方案](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/4187eb359069796b254be54c5d271546ce1e1c25/docs/stability-acceptance.md)逐级推进。

| 轮次 | 改变的变量 | 看什么 |
| --- | --- | --- |
| 短测定位 | 合并网络事件前后、强制 GC 开关、页面是否可见 | 用 [DevEco Profiler Energy](https://developer.huawei.com/consumer/cn/doc/harmonyos-Guides/ide-profiler-energy/) 对齐 CPU、温度、网络变化和日志，逐个变量对比。 |
| 2 小时 | 退后台、锁屏、仅启动进程退出、扩展销毁分别测试 | 确认哪些场景能继续转发，哪些需要用户再次授权或启动。用户强制停止单独记录，不计作意外断线。 |
| 8 小时 | 拔线后整夜空闲。不同夜晚轮换无 VPN、ClashBox、LinkFlow 正常与低功耗 | 早上先发非缓存请求，再打开客户端。记录首次结果、耗时、是否需要手动操作及整机耗电。首次失败不得用第二次成功覆盖。 |
| 24 / 48 / 72 小时 | 日常使用、持续业务、完全空闲分别开展 | 记录异常断流、最长中断、自动恢复是否成功、CPU、温升、内存和 fd 趋势。计划断网另计，供电变化分段。 |

对照时统一设备、起始电量区间、网络与信号条件、授权出口、分流规则、负载和时长。无 VPN 组仅用于整机耗电基线。每次只运行一个 VPN。空闲组不做额外定时访问，无法观测的时间标注未知。持续业务组才适合估算中断时长。所有证据使用脱敏字段，不记录原始地址、节点、密钥、设备号和应用私有内容。

**第一轮交付判据**　一次真实切网只触发必要的恢复，重复事件不引起额外重置。冻结或退出 UI 后，扩展的实际行为有证据。故障恢复有执行记录，撤权后无新拨号。未测流量不显示成零，未验证端到端时不宣称业务畅通。以实际电量和首请求体验决定是否保留更激进的节电策略。

## 5. 可直接转给 Antigravity 的开发任务

请先对照 develop 的 4187eb3 和最新代码核实本文所列路径。如果后来已有修复，补回归测试，避免重复改写。保留路线 A 和既有六阶段基线。

1. 打通本机授权测试配置和真实请求证据。区分演练、核心就绪、空闲未知与端到端可用。让通知使用真实统计，区分零值和缺失值。
2. 在扩展内统一网络事件与恢复操作。用重复能力回调、旧网络迟到丢失、无网恢复、同网 DNS 变化、用户停止和授权撤销做可重放测试。分别断言核心重置数、实际拨号次数和新旧会话隔离。
3. 将页面可见性与屏幕状态拆开，确认运行中的核心收到电源模式变化。修复正常档内存上限恢复，比较去掉双重强制回收前后的 GC、CPU、内存和请求耗时。缩减重复读盘、全量日志写入及纯展示刷新。
4. 记录系统终止原因和功耗估算，敏感字段在写盘前过滤。更新阶段二真机手册和脱敏模板，按第 4 节分轮验证。每项标明“源码检查”“自动化验证”“真机确认”或“待验证”，保留历史证据。仅在 develop 分批提交，报告改动、测试、阻塞与提交号。
