# LinkFlow 上架候选版（RC）检查与待办清单

本文档记录 LinkFlow 面向 HarmonyOS 7.0（API 26）普通第三方开发者发布的合规检查、隐私与权限声明、许可证核对以及上架前仍须在本机和真机完成的待办项。

## 一、已完成核查（当前工作区状态）

1. **正式界面与调试隔离**
   - 桌面名称为 `LinkFlow`（`app/AppScope/resources/base/element/string.json` 与 `app/entry/src/main/resources/base/element/string.json`）。
   - 正式用户界面（首页、配置、分流、流量统计、设置与隐私、诊断日志、通知卡片）已清理开发/测试口吻（如「已在测试机核对」「无探针」「无公开入口探针」等），保留面向用户的「检查连接」「测速」、真实错误说明与风险提示。
   - 工程调试页 `ProbeDebugPage.ets` 仅在 `bundleManager.getBundleInfoForSelfSync(...).appInfo.debug === true`（Debug 构建）下于设置页显示，页面自身亦在 `aboutToAppear()` 执行 fail-closed 拦截；Release 构建不可见也不可达。
   - 版本号严格从已安装包读取（`SystemProbeService.getInstalledVersionDisplay()`）；读取失败时返回 `版本未获取`，绝不硬编码正式版本号或伪造正式版标识。

2. **最小权限声明（与 `app/entry/src/main/module.json5` 一致）**
   - `ohos.permission.INTERNET`：仅用于通过用户主动导入并选中的代理配置转发所选应用的网络请求，以及用户点击「读取」时单次拉取订阅。
   - `ohos.permission.GET_NETWORK_INFO`：仅用于感知 Wi-Fi / 移动网络切换、核对系统 VPN 接口状态，实现断网暂停与复网恢复。
   - `querySchemes`（当前 49 项，保守上限 50）：仅在本机按需查询常用应用的公开打开入口，**未申请** `GET_BUNDLE_INFO_PRIVILEGED`、`GET_INSTALLED_BUNDLE_LIST` 或 `MANAGE_VPN`，不采集或上传本机应用清单与搜索词。
   - 系统 VPN 授权与通知权限均由系统原生弹窗逐项触发，用户可随时在系统设置中撤回。

3. **隐私与数据安全边界**
   - 不内置任何节点或订阅，不自动读取剪贴板，不自动访问粘贴的链接，不跟随未确认重定向。
   - 节点凭据仅存放在 HarmonyOS Asset 安全密钥库（失败时拒绝回退明文）；订阅更新地址默认不保存，须用户显式开启加密保存。
   - 设置页提供「隐私说明与权限用途」本地离线可读说明、分项清除本地历史（流量/日志/延迟）以及匿名脱敏诊断导出预览。

4. **开源许可与对应源码核对（GPL-3.0-or-later + MIT）**
   - 项目主许可证：`LICENSE`（GNU GPL-3.0-or-later）与 `THIRD_PARTY_NOTICES.md`。
   - 上游 MIT 离线规则包许可证：`third_party/licenses/v2fly-domain-list-community-MIT.txt`、`third_party/licenses/gaoyifan-china-operator-ip-MIT.txt`。
   - 核心与工具链锁定信息及补丁：`third_party/sing-box-lock.json`、`third_party/patches/ohos-go-19667c7-interface-fd-leak.patch`。
   - 对应版本源码链接：
     - LinkFlow：`https://github.com/qiulei6386-stack/harmonyos-linkflow`
     - sing-box `v1.14.9`：`https://github.com/SagerNet/sing-box/tree/v1.14.9`
     - ohos-go `v1.26.5-beta1`：`https://github.com/star4277/ohos-go/tree/v1.26.5-beta1`

---

## 二、上架前仍须完成的待办事项（本机 / AGC / 真机）

1. **正式包名迁移与版本号晋升（禁止擅自在本轮修改）**
   - 当前工程保留 `bundleName: "com.linkflow.harmonyos.probe"` 与 `versionName: "1.0.0-beta.1"`，以便延续现有真机测试数据。
   - 正式上架前须按 [package-name-migration-plan.md](./package-name-migration-plan.md) 在 AppGallery Connect（AGC）注册正式包名、更新 `app.json5` 的 `bundleName`、`versionName` 与 `versionCode`，并重新核验 VPN 扩展与安全密钥库迁移路径。
2. **独立托管隐私政策网页与备案资质**
   - 将应用内隐私说明同步发布至长期稳定的公开 HTTPS 页面，并在上架前替换设置页及 AGC 控制台中的隐私政策 URL。
   - 按华为应用市场 / 目标区域法规核实 VPN 与网络连接类应用的上架资质、ICP 备案及安全合规审查材料。
3. **DevEco Studio 26 Debug 与 Release 双构建验证**
   - 在本机使用 DevEco Studio 26.0.0 Release 分别构建 **Debug** 与 **Release** 包（ARM64）。
   - 验证 Debug 包可进入 `ProbeDebugPage`；验证 **Release 包** 中设置页完全不显示调试入口、且版本脚注忠实显示打包时的 `versionName (versionCode)`。
   - 同步核实 API 26 SDK 中 `querySchemes` 上限（200 vs 当前保守 50）及 `NetworkKit.connection.getConnectOwnerUid` 签名。
4. **对应源码发布标签（GPL-3.0-or-later 交付义务）**
   - 在正式签发 Release HAP 之前，为实际编译提交打上公开 Git Tag（含 `libsingbox.so` 对应构建脚本与 `ohos-go` 补丁），保证分发安装包与对应源码版本一一对应。
5. **真机全量验收与拔线长测（未实测前不宣称省电改善）**
   - 完成 [container-host-acceptance-plan.md](./container-host-acceptance-plan.md) 中的单主状态分流展示核对、控制文件一致性、系统撤权、快速重连、连续切网、唤醒首请求、断开后资源回落，以及脱离 USB 供电的 **2 小时 / 8 小时**四组功耗对照测试。
