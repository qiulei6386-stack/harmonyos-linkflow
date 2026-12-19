# LinkFlow 与 12 个鸿蒙 VPN 项目

2026 年 12 月 19 日 · [原版 HTML 报告](competitive-analysis-2026-12-19.html) · [开发任务与验收清单](client-improvement-plan.md)

对比基线为 [LinkFlow 2e97ca1](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4)。原版 HTML 可下载后在浏览器中查看。本页提供适合 GitHub 阅读的版本，并补充代码复核结果。

用户首先要能装上应用，然后要知道哪些请求真的走了 VPN。LinkFlow 已有分流的真机证据，下一步应降低安装门槛，让用户也能轻松核实分流结果。

[项目官网](https://qiulei6386-stack.github.io/harmonyos-linkflow/)　[开发源码](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop)　[本次发布](https://github.com/qiulei6386-stack/harmonyos-linkflow/releases/tag/v1.0.0-beta.1)

## 先看影响用户选择的三件事

### 安装还要自行编译

**12 个样本都提供 HAP**，其中多数仍需签名。LinkFlow 的首个预发布仅提供源码，用户还要准备工具链和编译网络核心。

### 知道规则对谁生效

只选卓易通时，**3 条新增 TCP 连接进入隧道**，未勾选的浏览器仍用原出口。这个正反对照适合展示给用户。[查看数据](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4/tests/stage2/2026-12-19-state-routing/README.md)

### 省电仍然没有排名

LinkFlow 有[空闲降档设计](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4/app/entry/src/main/ets/core/PowerPolicyEngine.ets#L303)。[ArkClash](https://github.com/VOD-Studio/ArkClash/blob/main/README.zh-CN.md) 也有后台优化。手头没有同机、同节点、同负载的整夜对照，还无法判断哪一款更省电。

## 我们有证据支持的优势

- **分流和断开都有对照记录。**  在[浏览器开关测试](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4/tests/stage2/2026-12-19-state-routing/README.md)中，国内测试网站的出口保持不变，境外测试网站的出口随 VPN 开关变化。三次正常断开、两次强停再启动后，首页均显示未连接。强停与再次打开之间仍有旧快照，系统撤权和被其他 VPN 替换还需补测。

- **没有选中有效应用时，阻止意外接管全机。**  LinkFlow 的[仅所选应用逻辑](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4/app/entry/src/main/ets/core/SplitTunnelStore.ets#L3771)在空名单时拒绝连接。[ProxyPane 使用说明](https://github.com/shpirt/proxypane/blob/83184bf4f4d77e6bd537d93b856fb6865b7b21e5/README.md#L9-L39)写明，手动名单为空时所有应用使用 VPN。两者对用户误操作的后果不同。

- **减少无意公开隐私的风险。**  LinkFlow 将节点凭据交给[系统 Asset Store](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4/app/entry/src/main/ets/services/HarmonyAssetVaultBackend.ets)，设置页提供[脱敏报告预览](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4/app/entry/src/main/ets/ui/SettingsTabView.ets#L460-L475)。ProxyPane 的说明提示配置明文保存和手动遮挡日志。[TunBox](https://github.com/xiaoli8571/TunBox)也使用系统凭据存储。这是具体的设计差异，不构成整款应用的安全评级。

- **愿意把失效和改进一起公开。**  早期[第二轮记录](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4/tests/stage2/2026-12-18-round2/README.md)中，三次切网冷却后文件描述符（FD）为 280、579、815。[第四轮](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4/tests/stage2/2026-12-18-round4/README.md)为 41、43、43，当时仍留有一条流。两组是不同历史构建，不能据此宣布本次版本长时间无泄漏。

- **宿主和具体子应用分开验证。**  [出境易和卓易通的单独实测](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4/tests/stage2/2026-12-19-host-routing/README.md)记录到代理回传。[最新复测](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4/tests/stage2/2026-12-19-state-routing/README.md)同时验证名单外应用的出口。宿主级数据不能保证所有内部应用、UDP 和 IPv6 都走同一路径。其他项目也有真机证据，例如[ProxyPane 的局域网验证](https://github.com/shpirt/proxypane/blob/main/docs/evidence/2026-12-17-tablet-lan-routing.md)。

## 我们最容易输掉用户的地方

**第一次打开。**  现在的[真机分流页](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/main/docs/assets/routing.png)同时出现已应用、未核实安装、流量覆盖未验证。三者分别描述规则、可见性、流量证据，却让人难以判断下一步。在主界面只给一个可操作结论，详情再解释限制。

**订阅导入之后。**  LinkFlow 的[Clash 解析代码](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4/app/entry/src/main/ets/core/AirportSubscriptionParser.ets#L691)会在进入后续配置段时结束节点提取。不要承诺完整迁移原策略组。[TunBox](https://github.com/xiaoli8571/TunBox)更适合希望沿用现有规则的用户。LinkFlow 当前有[逐个节点的 TCP 延迟检测](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4/app/entry/src/main/ets/pages/Index.ets#L1403-L1421)，与整组测速和经过代理的真实请求是不同指标。

**跨设备与日常操作。**  [NekoBox4Harmony](https://github.com/xiaoli8571/NekoBox4Harmony)提供订阅用量、备份和中英界面。[ArkClash](https://github.com/VOD-Studio/ArkClash/blob/main/README.zh-CN.md)提供桌面卡片和分设备打包。LinkFlow 官网已双语，应用仍是简体中文。面向香港用户，繁中、英文与清晰的安装升级说明比增加主题数量更直接。

**建议的产品定位** 　让普通用户选得明白、知道哪些应用经过 VPN，断开后能确认已经停止。待同机对照完成后，再公布长期稳定性结论。

## 源码复核补充

截至本次基线，LinkFlow 已有[单节点 TCP 检测](../app/entry/src/main/ets/pages/Index.ets#L1403-L1421)、[已用量、总量和到期日](../app/entry/src/main/ets/ui/ProfilesTabView.ets#L223-L258)、[手动刷新与差异确认](../app/entry/src/main/ets/pages/Index.ets#L1584-L1694)及[通知快捷动作](../app/entry/src/main/ets/core/ConnectionNotificationService.ets#L82-L128)。下一步补齐分组批量检测、剩余量、临期提醒、可选自动刷新，以及完整的备份恢复。

同一会话关闭再打开自动重连后，离线逻辑复现发现恢复调度被阻止。详见[对照结果与回归要求](client-improvement-plan.md#reconnect)。当前没有据此判定真机发生断流。

## 逐项对照

点击名称查看仓库，点击版本查看实际附件。版本按 GitHub Releases 接口返回的首条公开发布计，包含预发布，日期为北京时间。Star 反映关注度，不能换算成日活、安装量或实测性能。

| 项目及关注度 | 最新公开发布 | 文档可核对的特点 | 对 LinkFlow 的启发 |
| --- | --- | --- | --- |
| [LinkFlow](https://github.com/qiulei6386-stack/harmonyos-linkflow)<br>sing-box <br>0 ★　0 forks | [v1.0.0-beta.1](https://github.com/qiulei6386-stack/harmonyos-linkflow/releases/tag/v1.0.0-beta.1)<br>2026-12-19 · 预发布 仅源码 | 仅源码。当前提供按应用选择、直连例外、网站分流和容器预设。 [本轮真机实测](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/2e97ca14a3cd2e045ce3ec69997da3b237b6fcb4/tests/stage2/2026-12-19-state-routing/README.md) | 下一步最好让第一次使用的用户也能看懂当前规则与实际连接的区别。 |
| [ClashBox](https://github.com/xiaobaigroup/ClashBox)<br>mihomo <br>5,113 ★　311 forks | [1.7.4](https://github.com/xiaobaigroup/ClashBox/releases/tag/1.7.4)<br>2026-04-02 未签名 HAP | 覆盖手机、平板、折叠屏和电脑，项目文档介绍了在特定后台选项下恢复核心的机制。 | 优先把它作为同一台手机上的后台对照。GitHub 关注度和历史反馈都不能代替实测。 |
| [TunBox](https://github.com/xiaoli8571/TunBox)<br>mihomo <br>154 ★　10 forks | [v0.9.9.4](https://github.com/xiaoli8571/TunBox/releases/tag/v0.9.9.4)<br>2026-12-09 未签名 HAP | 整组测速、按订阅分组、网站拦截、可视化规则，并能沿用订阅中的策略组与规则。 | 导入兼容性差距很具体。LinkFlow 应在保存前告知用户哪些节点、分组、规则会保留。 |
| [ArkClash](https://github.com/VOD-Studio/ArkClash)<br>mihomo <br>149 ★　13 forks | [v0.7.4-beta.2](https://github.com/VOD-Studio/ArkClash/releases/tag/v0.7.4-beta.2)<br>2026-12-19 · 预发布 未签名 HAP | 提供手机与平板／二合一两类包，具备桌面卡片、连接与 DNS 检查、备份。已安装应用选择受权限与包型限制。 [权限条件](https://github.com/VOD-Studio/ArkClash/blob/main/docs/usage.md) | 先借鉴权限受限时的应用选择体验和连接排障。不同机型应分别记录覆盖范围。 |
| [Bettbox](https://github.com/htoay/Bettbox)<br>mihomo <br>103 ★　2 forks | [ohos-v1.20.4](https://github.com/htoay/Bettbox/releases/tag/ohos-v1.20.4)<br>2026-12-15 未签名 HAP | 移植项目。维护真机状态表，列出后台任务机制和已知限制。 | 按系统版本列出可用、待验与受限能力，避免笼统写“支持”。 |
| [NekoBox4Harmony](https://github.com/xiaoli8571/NekoBox4Harmony)<br>sing-box <br>97 ★　9 forks | [v2.7.0](https://github.com/xiaoli8571/NekoBox4Harmony/releases/tag/v2.7.0)<br>2026-11-01 设备签名及未签名 HAP | 有批量延迟测试、订阅配额与到期时间展示、备份恢复、中英界面。 | 最适合对照日常节点维护。优先按需批量检测和失败原因，再做配置迁移。 |
| [Karing Harmony HAP](https://github.com/ks-lm-kf/harmony-kslmkf-karing-hap)<br>sing-box 衍生版 <br>95 ★　4 forks | [v1.12.1](https://github.com/ks-lm-kf/harmony-kslmkf-karing-hap/releases/tag/v1.12.1)<br>2026-12-14 HAP，签名范围未核实 | 发布仓库，明确写明此处未附完整源码。这里只对比分发形式。 | 发包时配套版本源码、构建说明、校验值和第三方声明。 |
| [ProxyPane](https://github.com/shpirt/proxypane)<br>sing-box <br>3 ★　0 forks | [v0.1.5](https://github.com/shpirt/proxypane/releases/tag/v0.1.5)<br>2026-12-17 未签名 HAP | 支持简繁英、平板分栏和批量测速。README 列有香港区应用市场入口。 [局域网测试](https://github.com/shpirt/proxypane/blob/main/docs/evidence/2026-12-17-tablet-lan-routing.md) | 和 LinkFlow 技术路线接近，最值得参考其安装引导和海外本地化。地区下载资格未实机验证。 |
| [LexiClash](https://github.com/peryixing-lab/LexiClash)<br>mihomo <br>14 ★　3 forks | [v1.3.1](https://github.com/peryixing-lab/LexiClash/releases/tag/v1.3.1)<br>2026-12-18 未签名 HAP | 提供桌面卡片、应用市场邀请测试入口、订阅管理和 WebDAV 备份。 [更新日志](https://github.com/peryixing-lab/LexiClash/blob/main/CHANGELOG.md) | 邀请测试可作渠道参考，不能据此断言已正式上架。 |
| [HarmonyOS-sing-box](https://github.com/huixiao666/HarmonyOS-sing-box)<br>sing-box <br>5 ★　2 forks | [1.1.2](https://github.com/huixiao666/HarmonyOS-sing-box/releases/tag/1.1.2)<br>2026-12-18 未签名 HAP | 支持核心版本切换，提供运行指标、网络质量工具和多种配置入口。 | 把详细指标收在诊断页，让首页只显示当前作用范围、连接状态与下一步。 |
| [ReedBox](https://github.com/RzdPai/ReedBox)<br>sing-box <br>5 ★　1 forks | [v0.5.70](https://github.com/RzdPai/ReedBox/releases/tag/v0.5.70)<br>2026-11-21 未签名 HAP | 支持多种协议和链式代理，说明了导入时只提取订阅节点。 | “读取到节点”和“完整沿用原有规则”要给出不同反馈。 |
| [Clash Mate](https://github.com/levinrinco/Clash-Mate-for-HarmonyOS)<br>mihomo <br>49 ★　5 forks | [v2.11.36.1](https://github.com/levinrinco/Clash-Mate-for-HarmonyOS/releases/tag/v2.11.36.1)<br>2026-10-23 未签名 HAP | 桌面快捷连接和实况窗，文档区分一键清理与单独划掉应用的行为。 | 补齐通知与快捷操作，明确什么情况下需要用户主动重连。 |
| [PaperBox](https://github.com/wuqiangroy/PaperBox)<br>sing-box <br>11 ★　0 forks | [v3.1.2](https://github.com/wuqiangroy/PaperBox/releases/tag/v3.1.2)<br>2026-10-26 未签名 HAP | 衍生项目，首页提供流量与内存概况，以及规则、全局、直连选择。 | 可借鉴状态可视化，低功耗档无需频繁采集全部指标。 |

## 下一阶段建议

- **优先让用户用上。**  先核对 VPN 权限与分发资格，提供清楚的测试渠道和升级方法。开发者预览可提供可复现的无签名构建、校验值、对应源码和依赖声明。普通用户需要经过许可的安装渠道。切勿公开本机调试签名或证书。

- **分流只用一行说明结果。**  规则生效后显示“已为卓易通启用规则”。未连接时显示“已选择，连接后生效”。连接后仍未确认规则时显示“尚未确认，请重新检查”。保留“查看详情”，注明容器限制，允许手动检查，不在后台持续探测。

- **把维护节点的时间降下来。**  引入用户主动触发的分组批量检测、限并发和取消。把节点可达、代理请求成功、实际出口分开展示。订阅更新时预览新增、失效和未被导入的规则，失败可回退。

- **同机对比 ClashBox 的保活与耗电。**  固定手机、系统版本、Wi-Fi、节点、应用范围、亮度与起始电量区间，分别测无 VPN、ClashBox、LinkFlow 标准和低功耗。先各做 2 小时筛查，再交错安排每组至少 3 次 8 小时拔线锁屏。唤醒后先让受管浏览器请求非缓存内容，再打开客户端。记录每小时电量百分点、首请求成功率、时延、主动重连次数。另做 10 轮切网，冷却后核对 FD 和活动连接。没有同条件记录前不作省电排名。

## 样本与局限

本次是公开仓库与发布资料对照，没有安装或运行第三方客户端。对比样本有意选择带发布记录的项目，含移植、衍生和分发仓库，不代表整个 GitHub。项目自述的地区上架、邀请测试和功能未经独立装机验证。没有可靠匹配到用户所说的 FunBox 仓库，故未纳入。数据源为各仓库主页、[GitHub 仓库接口](https://docs.github.com/en/rest/repos/repos#get-a-repository)及[Releases 接口](https://docs.github.com/en/rest/releases/releases#list-releases)。
