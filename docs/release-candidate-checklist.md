# LinkFlow 发布候选检查清单

当前开发版为 `com.qiulei.linkflow`，版本 `1.0.0-beta.2`（`1000101`）。包名已在 AppGallery Connect 登记，尚未公开发布。构建与安装进展见[合并与验证记录](beta2-integration-verification.md)。以下清单用于发布前复核。

## 应用身份与界面

- [ ] 核对 [app.json5](../app/AppScope/app.json5)、签名配置、打包结果与后台登记的包名一致。新旧两版桌面名称均为 **LinkFlow**，请按包名和签名区分。旧版 `com.linkflow.harmonyos.probe` 保留，数据、凭据和系统授权不会自动迁移。参见[两版并存与数据说明](package-name-migration-plan.md)。
- [ ] 在 DevEco Studio 26.0.0 Release 构建 ARM64 Debug 与 Release 包，核对页面清单与字节码中均无工程调试页和入口。保留测速、连接检查、脱敏诊断、真实错误与风险提示。
- [ ] 核实设置页通过 `SystemProbeService.getInstalledVersionDisplay()` 读取已安装版本，读取失败时显示「版本未获取」。

## 权限与隐私

- [ ] 按[模块清单](../app/entry/src/main/module.json5)复核 `ohos.permission.INTERNET` 的用途，涵盖流量转发、DNS、连接检查、测速、订阅和规则更新。逐项验证按需操作，以及自动更新和定时测速的开关与关闭行为。
- [ ] 核实 `ohos.permission.GET_NETWORK_INFO` 用于感知网络变化、核对系统 VPN 与恢复连接。检查首次授权、拒绝、撤回和通知行为。
- [ ] 核实 `ohos.permission.KEEP_BACKGROUND_RUNNING` 和受限的 `ohos.permission.KEEP_BACKGROUND_RUNNING_SYSTEM` 只用于「后台保活」。后一项上架前须单独申请，没有获批就从清单里删掉，LinkFlow 会改用数据传输。向审核说明任务类型、每 30 分钟约 15 KB 的流量、常驻通知、「不显示系统通知」和关闭方法。
- [ ] 核实 `querySchemes` 的 50 个公开入口与实际用途一致，并在 API 26 验证查询兼容性。工程未申请 `GET_BUNDLE_INFO_PRIVILEGED`、`GET_INSTALLED_BUNDLE_LIST` 或 `MANAGE_VPN`。确认不上传本机应用清单或搜索词。
- [ ] 验证无内置节点、订阅和自动剪贴板读取。检查凭据的 HarmonyOS Asset 保护、私有运行配置的读取与清理、订阅地址保存选项和重定向处理。
- [ ] 检查离线隐私说明、历史记录分项清除和脱敏导出预览。根据实际联网和数据处理行为复核[隐私政策草稿](privacy-policy-draft.md)，对外分发前发布稳定的 HTTPS 页面，同步应用与后台链接。

## 分发、许可与验收

- [ ] 核实目标地区的 VPN 类应用准入、备案适用性与审核材料。单独确认 AppTest 邀请方式和适用对象，核实前不发布公开安装邀请或本机调试包。
- [ ] 核对 [GPL-3.0-or-later](../LICENSE)、[第三方声明](../THIRD_PARTY_NOTICES.md)、[域名规则许可](../third_party/licenses/v2fly-domain-list-community-MIT.txt)和 [IP 规则许可](../third_party/licenses/gaoyifan-china-operator-ip-MIT.txt)。
- [ ] 归档构建所用的精确提交、对应源码、[工具链锁定信息](../third_party/sing-box-lock.json)、[FD 修复补丁](../third_party/patches/0001-ohos-go-19667c7-fix-net-ifaddrs-fd-leak.patch)及构建脚本。分发前核对源码标签与实际产物一致。上游版本为 [sing-box v1.14.9](https://github.com/SagerNet/sing-box/tree/v1.14.9) 和 [ohos-go v1.26.5-beta1](https://github.com/star4277/ohos-go/tree/v1.26.5-beta1)。
- [ ] 按[真机验证手册](client-v1-build-and-verification.md)与[宿主验收方案](container-host-acceptance-plan.md)检查分流范围、扩展回执、系统撤权、连续切网、重连、唤醒首请求及断开后资源回落。完成 2 小时和 8 小时的四组拔线功耗对照后再评估省电效果。
