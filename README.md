<p align="center">
  <img src="docs/assets/icon.png" width="88" alt="LinkFlow">
</p>
<h1 align="center">LinkFlow</h1>
<p align="center"><strong>鸿蒙 HarmonyOS 7.0 原生 VPN 客户端</strong></p>
<p align="center">
  简体中文 · <a href="README.en.md">English</a> · <a href="https://qiulei6386-stack.github.io/harmonyos-linkflow/">项目官网</a> · <a href="https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop">开发源码</a> · <a href="https://github.com/qiulei6386-stack/harmonyos-linkflow/releases/tag/v1.0.0-beta.1">版本说明</a>
</p>

LinkFlow 是开源的鸿蒙 VPN 客户端，使用 ArkTS、ArkUI 和 sing-box。打开**智能分流**并连接后，出境易、卓易通和华为浏览器会按网站规则自动选择直连或代理，其他应用沿用原来的网络。无需手填应用名或包名。

**[查看简化版源码](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop)** · [三应用真机报告](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/README.md) · [拔电测试报告](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/linkflow-unplugged-20261219.md)

智能分流的单开关界面已合入 `develop`。[v1.0.0-beta.1](https://github.com/qiulei6386-stack/harmonyos-linkflow/releases/tag/v1.0.0-beta.1) 是较早的源码预发布版。体验最新功能请从 `develop` 自行编译和签名。项目不提供安装包、节点或订阅服务。

## 真机界面

<table>
  <tr><th>首页</th><th>分流（早期界面）</th><th>设置</th></tr>
  <tr>
    <td align="center" width="33%"><img src="docs/assets/home.png" alt="LinkFlow 首页的连接状态"></td>
    <td align="center" width="33%"><img src="docs/assets/routing.png" alt="早期版本的应用选择界面"></td>
    <td align="center" width="33%"><img src="docs/assets/settings.png" alt="LinkFlow 设置页"></td>
  </tr>
</table>

这些截图裁自早期 HarmonyOS 真机。新版把应用选择和网站规则移到了右上角的「高级设置」。

## 开启智能分流

1. 在「配置」导入有权使用的节点或订阅，核对解析结果并选择节点。
2. 进入「分流」，打开「智能分流」，核对三款应用。出境易和卓易通里的后台请求也可能参与分流。
3. 未连接时，点「确认开启」，再回「首页」连接。已连接时，直接点「重新连接并生效」。

想只选浏览器或自定义网站规则，点「分流」右上角的齿轮。关闭智能分流时先核对将要恢复的范围。要断开 VPN，请回到「首页」操作。

## 真机实测 · 2026 年 12 月 20 日

测试使用[简化版 `91f12eb`](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/91f12eb61bbc93e70cbb9a287b5f0e4092322619)，网络为 Wi-Fi / IPv4。[579 项离线测试](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/verification.md)全部通过。以下为真机结果。

| 检查项 | 观察结果 |
| --- | --- |
| 三款应用同时分流 | 36 次同步采样中，第 12–14 次连续观察到三款应用同时进入 VPN 隧道。第 12 次记录到出境易 1 条、卓易通 4 条、华为浏览器 19 条连接。 |
| YouTube、Google、ChatGPT | 用户确认出境易内可以播放 YouTube 视频，ChatGPT 收到新回复。华为浏览器的 Google 搜索结果匹配本次随机测试词。 |
| 直连与代理 | 微信刷新时 Wi-Fi 连接峰值为 32，隧道连接为 0。浏览器连接、断开、重连时，国内测试站的出口保持不变，境外测试站的出口在断开时改变，重连后恢复。 |
| 断开与重连 | 一次正常断开约 1.9 秒后，系统隧道和 VPN 扩展进程均已退出，首页显示未连接。重连后应用名单与原配置一致。 |

浏览器出口对照只覆盖两个测试站，无法完全排除缓存影响。容器内每款应用的最终出口仍需分别核实。QQ 本次没有足够样本。

[详细真机报告](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/README.md) · [36 次同步采样](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/tri-overlap.csv) · [82 个观察窗口](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/tri-summary.csv) · [18 次网页检查](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage2/2026-12-20-smart-routing/three-apps/tri-pages.csv)

## 拔电过夜与锁屏观察

**更新前的手机在 8 小时 30 分内，整机电量从 71% 降到 68%，下降 3 个百分点。** 记录时间为 12 月 19 日 22:39 至次日 07:09（北京时间）。早晨浏览器显示了当天的新结果。两张电池页中的 4% 是 LinkFlow 在各自统计时段内的耗电占比。缺少关闭 VPN 的对照和整夜日志，无法据此推算 LinkFlow 的额外耗电、评价简化版续航或确认整夜不断线。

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
