<p align="center">
  <img src="docs/assets/icon.png" width="88" alt="LinkFlow">
</p>
<h1 align="center">LinkFlow · 开源鸿蒙 VPN 客户端</h1>
<p align="center">鸿蒙原生 VPN · MINI-BOX 与 sing-box 双内核</p>
<p align="center">
  简体中文 · <a href="README.en.md">English</a> · <a href="https://qiulei6386-stack.github.io/harmonyos-linkflow/">项目官网</a> · <a href="https://qiulei6386-stack.github.io/harmonyos-linkflow/guide/">使用指南</a> · <a href="https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop">开发源码</a> · <a href="https://github.com/qiulei6386-stack/harmonyos-linkflow/releases">版本发布</a>
</p>

LinkFlow 是为 HarmonyOS 7.0（API 26）手机开发的原生 VPN 客户端，界面使用 ArkTS 和 ArkUI。开发版支持 LinkFlow 自主研发的 MINI-BOX 与 sing-box。

打开**智能分流**并连接后，出境易、卓易通和华为浏览器会按网站规则自动选择直连或代理。其他应用沿用原来的网络。无需输入应用名或包名。

**目前尚未上架，也没有公开安装包。** 要试用最新功能，请从 [`develop` 分支](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop)自行[编译和签名](#从源码构建)。请自备有权使用的连接配置。项目不提供节点或订阅服务。

## MINI-BOX 自研内核

新用户在 [开发版](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/82bf1dd7a2809c301849af913f0810859bdc376c) 中直接连接即可。**兼容的配置默认使用 MINI-BOX**。自动模式会先检查节点、分流规则、指定出口和备用节点。如果 MINI-BOX 无法完整支持这份配置，应用会在连接前选用通过校验的 sing-box 配置。老用户升级保留原选择。断开后，可在「设置 → 网络内核」切换自动或手动指定内核。

LinkFlow 自主研发了 [MINI-BOX 的分流、DNS 缓存和出口选择逻辑](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/82bf1dd7a2809c301849af913f0810859bdc376c/core/mini-box)。独立 Go 模块仅使用标准库和模块内代码。应用还使用 gVisor 处理 TCP/IP，并在[部分协议适配](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/82bf1dd7a2809c301849af913f0810859bdc376c/core/linkflow-singbox/pkg/engine)中使用 sing、sing-shadowsocks2、quic-go 等[开源组件](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/82bf1dd7a2809c301849af913f0810859bdc376c/THIRD_PARTY_NOTICES.md)。

### 2026 年 12 月 26 日测试结果

| 测试 | 结果 |
| --- | --- |
| [鸿蒙真机 · 较早构建 cf5ece5](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/67a5d893da3d13e6ab85f56ced91adacb71bb5f7/tests/stage2/2026-12-26-mini-tail/device/README.md) | 华为浏览器访问的 3 个公开页面均有响应。恢复原配置后锁屏 12 分钟，13 次采样均见原 VPN 进程、隧道及同一会话回执。 |
| [智能分流 · 固定离线样本](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/34fd3def7a817f0a6eda57581a4b823ec5906a13/tests/stage2/2026-12-26-mini-default/reroute/README.md) | 301 个国内样本中，MINI-BOX 直连了 296 个，其余 5 个经节点。472 个境外样本均经节点。 |
| [TLS 票据 · Linux 模拟](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/34fd3def7a817f0a6eda57581a4b823ec5906a13/tests/stage2/2026-12-26-mini-default/performance/README.md) | 24 组配对中，40 并发整页完成时间的中位数下降 5.91%。串行短连接的 P95 增加 1.15%，P99 增加 6.09%。变化按每对百分比取中位数。 |

真机测试时接着 USB，未验证整夜不断联或拔电续航。新装自动选核与最新优化已完成[离线验证](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/34fd3def7a817f0a6eda57581a4b823ec5906a13/tests/stage2/2026-12-26-mini-default/README.md)，尚待真机复测。

## 版本与验证进度

| 版本 | 进度与证据 |
| --- | --- |
| Beta 2 开发版 [`2c74f2f`](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/2c74f2f82340beed7797a4e3a64dcc64e60c521e) | 可一键开启智能分流，首次启动可离线阅读隐私说明，之后可撤回同意、清除记录。[641 项离线测试](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/docs/beta2-privacy-validation.md)全部通过。新增隐私流程待真机复核。 |
| 智能分流实测版 [`91f12eb`](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/91f12eb61bbc93e70cbb9a287b5f0e4092322619) | [三应用真机报告](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/README.md)记录了同时进入隧道的连接。[拔电测试](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/linkflow-unplugged-20261219.md)使用更早的构建。 |
| GitHub 预发布版 [v1.0.0-beta.1](https://github.com/qiulei6386-stack/harmonyos-linkflow/releases/tag/v1.0.0-beta.1) | 仅提供较早的源码快照。 |

## 真机界面

<table>
  <tr><th>首页</th><th>分流（早期界面）</th><th>设置</th></tr>
  <tr>
    <td align="center" width="33%"><img src="docs/assets/home.png" alt="LinkFlow 首页的连接状态"></td>
    <td align="center" width="33%"><img src="docs/assets/routing.png" alt="早期分流页中选择参与 VPN 的应用"></td>
    <td align="center" width="33%"><img src="docs/assets/settings.png" alt="LinkFlow 后台运行、低功耗与自动重连设置"></td>
  </tr>
</table>

这些截图裁自早期 HarmonyOS 真机。新版把应用选择和网站规则移到了右上角的「高级设置」。

## 如何在鸿蒙手机上按应用分流？

1. 打开「配置」，点「扫码添加」或「粘贴导入」，核对解析结果并选择节点。
2. 进入「分流」，打开「智能分流」，核对三款应用。出境易和卓易通里的后台请求也可能参与分流。
3. 未连接时，点「确认开启」，再回「首页」连接，首次连接时按系统提示授权 VPN。已连接时，直接点「重新连接并生效」。

想只选浏览器或自定义网站规则，点「分流」右上角的齿轮。关闭智能分流时先核对将要恢复的范围。要断开 VPN，请回到「首页」操作。

**为什么选了应用，部分网站仍然直连？** 系统 VPN 决定哪些应用进入隧道，所选内核再按网站规则决定每次请求的去向。详见[配置导入、应用分流与问题排查指南](https://qiulei6386-stack.github.io/harmonyos-linkflow/guide/)。

## 隐私与数据管理

Beta 2 首次启动时可离线阅读[隐私政策](https://qiulei6386-stack.github.io/harmonyos-linkflow/privacy.html)和[个人信息权利说明](https://qiulei6386-stack.github.io/harmonyos-linkflow/rights.html)。同意后可在「设置 → 隐私与数据控制」清除记录或撤回同意。撤回会停止 LinkFlow 的 VPN，保留已保存的配置和记录。系统 VPN 授权需单独管理。

## 真机实测 · 2026 年 12 月 20 日

本次使用[简化版 `91f12eb`](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/91f12eb61bbc93e70cbb9a287b5f0e4092322619)，网络为 Wi-Fi / IPv4。该构建另通过了 [579 项离线测试](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/verification.md)。

| 检查项 | 观察结果 |
| --- | --- |
| 三款应用同时分流 | 36 次同步采样中，第 12–14 次连续观察到三款应用同时进入 VPN 隧道。第 12 次记录到出境易 1 条、卓易通 4 条、华为浏览器 19 条连接。 |
| YouTube、Google、ChatGPT | 用户确认出境易内可以播放 YouTube 视频，ChatGPT 收到新回复。华为浏览器的 Google 搜索结果匹配本次随机测试词。 |
| 直连与代理 | 微信刷新时 Wi-Fi 连接峰值为 32，隧道连接为 0。浏览器连接、断开、重连时，国内测试站的出口保持不变，境外测试站的出口在断开时改变，重连后恢复。 |
| 断开与重连 | 一次正常断开约 1.9 秒后，系统隧道和 VPN 扩展进程均已退出，首页显示未连接。重连后应用名单与原配置一致。 |

三款应用发起请求的时间不同，不能用 3 次重叠样本计算成功率。浏览器出口对照只覆盖两个测试站，无法完全排除缓存影响。容器内每款应用的最终出口仍需分别核实。QQ 本次没有足够样本。

[详细真机报告](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/README.md) · [36 次同步采样](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/tri-overlap.csv) · [82 个观察窗口](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/tri-summary.csv) · [18 次网页检查](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/tri-pages.csv)

## 拔电过夜与锁屏观察

**在更早的构建上，整机电量在 8 小时 30 分内从 71% 降到 68%，下降 3 个百分点。** 记录时间为 12 月 19 日 22:39 至次日 07:09（北京时间）。早晨浏览器显示了当天的新结果。两张电池页中的 4% 是 LinkFlow 在各自统计时段内的耗电占比。缺少关闭 VPN 的对照和整夜日志，无法据此推算 LinkFlow 的额外耗电或确认整夜不断线。简化版和 Beta 2 的续航需单独测试。

另一台 USB 供电的手机在约 8 小时的 8 次锁屏采样中，均能观察到 VPN 进程和系统隧道。两台设备的数据分开记录。

[拔电报告](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/linkflow-unplugged-20261219.md) · [电量原始读数（脱敏）](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/linkflow-unplugged-20261219.csv) · [USB 锁屏记录](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-19-wifi-overnight/README.md) · [版本与测试汇总](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/README.md)

早期记录包括[断开与强停复测](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-19-state-routing/README.md)和[两个容器的单独测试](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-19-host-routing/README.md)。

## 从源码构建

开发代码位于 [`develop`](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop)。构建目标为 HarmonyOS 7.0（API 26）、ARM64。

```sh
git clone --branch develop https://github.com/qiulei6386-stack/harmonyos-linkflow.git
cd harmonyos-linkflow
```

按[工具链说明](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/docs/stage2-architecture-and-toolchain.md)准备指定版本的 ohos-go 和 OpenHarmony NDK。将 `OHOS_GO_BIN` 指向该工具链的 `bin/go`，将 `OHOS_NDK_HOME` 指向 NDK 的 `native` 目录，运行 `bash scripts/build_libsingbox_ohos.sh`。随后用 DevEco Studio 26.0.0 Release 打开 `app/`，参照[构建与验证手册](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/docs/client-v1-build-and-verification.md)配置本地签名。

## 参与项目

欢迎[提交问题](https://github.com/qiulei6386-stack/harmonyos-linkflow/issues)或向 `develop` 发起合并请求。反馈时请附系统版本、应用版本、复现步骤和预期结果。请勿上传订阅地址、节点凭据、证书、密钥、设备标识或原始日志。

**开发者**　qiulei · [860332338@qq.com](mailto:860332338@qq.com)

**许可证**　[GPL-3.0-or-later](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/LICENSE) · [第三方组件声明](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/THIRD_PARTY_NOTICES.md)
