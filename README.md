<p align="center">
  <img src="docs/assets/icon.png" width="88" alt="LinkFlow">
</p>
<h1 align="center">LinkFlow</h1>
<p align="center"><strong>鸿蒙 HarmonyOS 7.0 原生 VPN 客户端</strong></p>
<p align="center">
  简体中文 · <a href="README.en.md">English</a> · <a href="https://qiulei6386-stack.github.io/harmonyos-linkflow/">项目官网</a> · <a href="https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop">开发源码</a> · <a href="https://github.com/qiulei6386-stack/harmonyos-linkflow/releases/tag/v1.0.0-beta.1">版本说明</a>
</p>

LinkFlow 是开源的鸿蒙 VPN 客户端，采用 ArkTS、ArkUI 和 sing-box 网络核心。你可以先选哪些应用使用 VPN，再让网站规则决定哪些请求直连、哪些走节点。例如，只选华为浏览器时，可以在浏览器内按网站分流，其他应用继续使用原来的网络。

**[v1.0.0-beta.1](https://github.com/qiulei6386-stack/harmonyos-linkflow/releases/tag/v1.0.0-beta.1) 是源码预发布版。** 当前需要自行编译和签名。项目不提供安装包、节点或订阅服务，请使用已获授权的配置。

## 真机界面

<table>
  <tr><th>首页</th><th>分流</th><th>设置</th></tr>
  <tr>
    <td align="center" width="33%"><img src="docs/assets/home.png" alt="LinkFlow 首页的连接状态"></td>
    <td align="center" width="33%"><img src="docs/assets/routing.png" alt="LinkFlow 分流页的应用选择"></td>
    <td align="center" width="33%"><img src="docs/assets/settings.png" alt="LinkFlow 设置页"></td>
  </tr>
</table>

以上为 HarmonyOS 真机截图的局部裁剪。当前应用界面为简体中文。

## 怎么用

1. **导入配置。** 粘贴单条链接、离线订阅内容或 HTTPS 订阅地址，先看解析结果，再保存。
2. **选择应用。** 按名称或别名搜索，也可手动勾选预设。可以只管理所选应用、让所选应用绕过 VPN，或确认后选择全部应用。
3. **设置分流。** 在选定范围内按网站自动分流，也可让所选应用都走节点。网站规则只匹配相应服务，选中某个网站不会自动接管同名应用。
4. **连接并查看流量。** 在首页确认范围后连接，查看连接时长和收发流量，在设置中调整低功耗模式和切网自动重连。

## 已验证的范围

[真机复测与 97 条脱敏记录](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop/tests/stage2/2026-12-19-state-routing)显示，华为浏览器在开关 VPN 的对照中，国内测试网站的出口保持不变，境外测试网站的出口随开关切换。三次正常断开、两次强停后冷启动，首页均恢复为未连接。

[出境易和卓易通的单独测试](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/develop/tests/stage2/2026-12-19-host-routing)观察到了宿主应用的代理流量。容器内每款应用的出口仍需分别验证。长时间锁屏稳定性和拔线耗电对照也在验证计划中。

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
