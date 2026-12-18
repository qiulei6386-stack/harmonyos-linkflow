# LinkFlow

**LinkFlow 是一款面向 HarmonyOS 7.0 的原生 VPN 客户端。** 设计目标是让你使用已有的授权配置，自主选择哪些应用走 VPN、哪些应用直连。项目不提供节点或订阅服务。

我们希望手机锁屏一夜后，第二天打开浏览器，**第一个网页就能正常加载，无需手动重连**。因此，我们优先解决切换网络后断流、显示已连接却无法上网和后台频繁唤醒耗电的问题。

> **阶段二开发中** · 正在接入 sing-box 网络核心，暂未发布 HAP 安装包。

[查看开发分支（develop）](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop) · [真机测试报告](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/docs/stage1-device-test-report.md) · [开发路线图](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/docs/requirements-baseline.md)

## 功能与特色（开发中）

- **按应用分流**　例如让工作应用走 VPN，视频应用直连。计划提供应用搜索、分类选择和手动添加。
- **切网后自动恢复**　从 Wi-Fi 切到蜂窝网络时重新检查连接。无网络时暂停重试，网络恢复后再尝试连接。
- **识别“假连接”**　检查系统隧道和网络核心的运行状态，再用真实请求确认能否联网。出现故障时，提供脱敏诊断报告，帮助定位断流原因。
- **降低待机耗电**　优先响应系统网络变化，减少定时轮询。离开界面后停止不必要的刷新。
- **通知栏快捷控制**　计划在通知栏显示连接状态和实时速率，方便直接断开或重连。

## 开发进度

| 阶段 | 进展 |
| --- | --- |
| 1 · 系统能力验证 | 已在 HarmonyOS 7.0 真机上完成 6 项测试，**4 项通过，2 项部分通过**。已验证 VPN 授权、测试隧道创建和网络切换事件。断开后界面状态未更新、邮件链接检测异常，相关[修复代码](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/docs/stage1-fixes-verification.md)已提交，待真机复测。 |
| **2 · 网络核心接入** | **进行中**。连接状态管理、重连策略和速率统计已通过逻辑测试。下一步编译完整的 ARM64 核心并打包，在真机上验证加载与流量转发。 |
| 3 · 后台稳定性与功耗 | 计划分别测试锁屏待机和持续使用，时长从 2 小时逐步增加到 72 小时，对比断流次数、恢复时间和耗电量。 |
| 4–6 · 分流、界面与交付 | 后续将完善按应用分流和六个主要界面，开展长时间真机回归测试并签名打包。 |

阶段一锁屏 15 分钟后，进程和测试路由仍在。**整夜连接、实际分流和省电效果仍待真机验证。** 详见[脱敏测试数据](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/tests/stage1/device_evidence.json)和[稳定性与功耗验收方案](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/docs/stability-acceptance.md)。

## 界面设计稿

下图展示计划中的六个界面。图中的流量、时长和电量均为示例数据。

[![LinkFlow 六个界面的深色主题设计稿，包含连接首页、配置管理和应用分流等页面](https://raw.githubusercontent.com/qiulei6386-stack/harmonyos-linkflow/develop/design/LinkFlow_UI_%E5%85%AD%E7%95%8C%E9%9D%A2.png)](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/design/LinkFlow_UI_%E5%85%AD%E7%95%8C%E9%9D%A2.png)

## 源码与文档

`main` 是项目首页，最新源码与测试记录在 [`develop` 分支](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop)。客户端使用 ArkTS 和 ArkUI，通过 HarmonyOS 7.0（API 26）的 `VpnExtensionAbility` 接入系统 VPN，网络核心采用 sing-box 内置 TUN。

[应用工程](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop/app) · [网络核心](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop/core/linkflow-singbox) · [架构与构建说明](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/docs/stage2-architecture-and-toolchain.md) · [真机测试手册](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/docs/stage2-device-test-runbook.md) · [GPL-3.0-or-later](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/LICENSE) · [第三方声明](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/develop/THIRD_PARTY_NOTICES.md)

## 联系开发者

- 开发者 qiulei
- 邮箱 [860332338@qq.com](mailto:860332338@qq.com)

反馈问题时，请说明系统版本、复现步骤和遇到的现象。提交代码或分享截图、日志前，请移除账号密码、订阅链接、令牌、签名配置、证书、密钥和设备标识。
