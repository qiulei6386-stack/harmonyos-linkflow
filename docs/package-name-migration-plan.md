# LinkFlow 包名与正式发布标识迁移方案（Plan Only — 暂不改动当前 `bundleName`）

> [!IMPORTANT]
> **当前约束与安全底线**：本文件仅为分阶段迁移技术方案，**不会**擅自修改 [`app/AppScope/app.json5`](../app/AppScope/app.json5) 中的当前标识 `com.linkflow.harmonyos.probe`，也**不会**在无明确用户备份确认前清空任何已保存配置或安全存储凭据。

---

## 1. 现状盘点（为何不能直接改名）

当前工程在 [`app/AppScope/app.json5`](../app/AppScope/app.json5) 中保留开发阶段标识：

- `bundleName`: `"com.linkflow.harmonyos.probe"`
- `versionCode`: `1000100`
- `versionName`: `"1.0.0-beta.1"`

在 HarmonyOS 7.0（API 26）中，`bundleName` 变更会被系统视为**全新独立应用**，将直接产生以下强耦合影响：

1. **沙箱数据隔离**：`/data/storage/el2/base/haps/entry/files/` 下的 `linkflow_profiles_v1.json`、`linkflow_split_v1.json`、`linkflow_settings_v1.json`、`linkflow_traffic_history_v1.json` 及离线规则包目录按 `bundleName` 严格隔离，新包名无法读取旧包名沙箱文件。
2. **平台安全密钥库隔离（`@kit.AssetStoreKit`）**：`SecureCredentialVault` 存入系统 AssetStore 的节点凭据（UUID/密码/REALITY 公钥与 Short ID）以及用户显式勾选保存的 HTTPS 订阅 URL，均按调用方 `bundleName + appIdentifier` 绑定访问控制，新包名**无法直接读取**旧包名写入的 AssetStore 条目。
3. **系统 VPN 授权与扩展绑定**：系统对 `LinkFlowVpnExtensionAbility` 的 VPN 授权按 `bundleName` 独立记录，迁移到新包名后用户首次连接需重新走一次系统公开 VPN 授权弹窗。
4. **本地自检与历史测试档案**：前五轮真机证据（`tests/stage2/2026-12-18*`）及本机签名 Profile 均绑定 `com.linkflow.harmonyos.probe`，保留历史证据原件不得改写。

---

## 2. 残留排查结果（本轮已清理 vs 仍保留边界）

| 检查项 | 当前状态 | 说明 |
| --- | --- | --- |
| 正式界面 `beta` 写死版本号 | **已清理** | `SettingsTabView.ets` 不再硬编码 `1.0.0-beta.1`，改为通过 `SystemProbeService.getInstalledVersionDisplay()` 动态读取 `bundleManager.getBundleInfoForSelfSync()` 返回的真实 `versionName (versionCode)`。 |
| 正式界面工程/探针术语 | **已隔离** | 首页、配置页、分流页、流量统计页、设置页均无 `Dry-Run`、`FD`、`sessionId`、`IDLE_UNKNOWN` 等工程字段；技术明细仅保留在“诊断日志”二级页及 Debug 构建隔离页。 |
| `ProbeDebugPage.ets` Release 防护 | **双层 fail-closed** | 第一层：`SettingsTabView` 仅在 `bundleManager` 返回 `appInfo.debug === true` 时显示入口；第二层：`ProbeDebugPage.aboutToAppear()` 与 `build()` 独立校验 `svc.isDebugBuild()`，Release 构建即使被直接路由进入也立即 `router.back()` 且不初始化任何控制器/定时器。 |
| `app.json5` `bundleName` 与 `versionName` | **保持不动（待正式发布窗口切换）** | 严格遵循“先列方案、不擅改正式标识、不清空用户配置”原则；当前 `com.linkflow.harmonyos.probe` 仅用于阶段二本机签名调试。 |
| 上架审核合规原则 | **透明合规** | 绝不通过隐藏功能、动态下发开关或规避检测方式应对审核；正式版构建需通过公开配置与明确构建 Profile（而非运行时藏匿）裁剪开发页面。 |

---

## 3. 分阶段无损包名迁移方案

### 阶段 A：在旧包名版本中补齐“用户主动加密导出 / 导入备份”能力（前置条件）

在切包名前，先于旧包名（`com.linkflow.harmonyos.probe`）发布一个过渡版本，提供**严格用户主动触发**的迁移备份包功能：

1. **导出范围**：仅包含用户显式选择的节点配置元数据 + 从 AssetStore 读出的受保护凭据 + 分流规则（`SplitTunnelStore`）+ 外观/低功耗设置（`AppSettingsStore`）；默认**不包含**诊断日志与流量历史。
2. **加密保护**：
   - 用户自行设置高强度临时迁移口令（不落盘、不记录日志、启用 `setWindowPrivacyMode(true)`）。
   - 使用系统 `@kit.CryptoArchitectureKit` 标准库（PBKDF2/Argon2 派生密钥 + AES-256-GCM 认证加密；**绝不自研密码学协议**）生成单一加密备份文件，通过系统公开 `DocumentViewPicker` 由用户自行保存至本地文件管理器。
   - 严禁导出明文 JSON，严禁自动上传云端，严禁静默读取剪贴板。

### 阶段 B：注册正式包名与分离 Debug / Release 构建 Profile

1. 在华为 AppGallery Connect（AGC）注册正式 `bundleName`（建议格式：`com.<owner>.linkflow` 或 `org.linkflow.harmonyos`，以项目负责人实际注册并通过审核的唯一包名为准）并签发独立正式签名证书与 Profile（绝不将 `.p12`/`.p7b`/`.cer` 提交至仓库）。
2. 在 DevEco Studio `build-profile.json5` 中建立独立的 `debug` 与 `release` 产品风味 / 构建配置：
   - **Release 构建**：
     - 使用正式 `bundleName` 与正式语义化 `versionName`（例如 `1.0.0`，去掉 `-beta.1`）。
     - 从 Release `main_pages.json` 移除 `pages/ProbeDebugPage` 路由，彻底排除工程探针代码（而非靠隐藏按钮规避审查）。
     - 保留完整 GPL-3.0-or-later 许可证文本、MIT 离线规则包许可与对应源码公开地址。
   - **Debug 构建**：
     - 可保留隔离的 `ProbeDebugPage` 及浏览器白名单探针安全校验，用于真机回归与低功耗基准验证。

### 阶段 C：用户侧无损迁移与双包并存过渡

1. 由于新旧 `bundleName` 不同，新正式版可与旧调试版在真机上并存，**不会自动覆盖或清空旧版任何数据**。
2. 用户安装正式包名版本后：
   - 在旧版点击“导出加密迁移备份”，输入自定义口令保存到本机。
   - 在新版配置页选择“导入加密迁移备份”，验证口令与 AES-GCM 完整性标签后，将凭据写入新版 AssetStore，将分流/设置恢复到新版沙箱（写入失败时整批回滚，不留半残数据）。
   - 首次点击连接时，通过系统标准弹窗完成新版包名的 VPN 授权。
   - 确认新版联网与分流正常后，由用户自行卸载旧版并删除临时备份文件。

### 阶段 D：切换前逐项检查清单

- [ ] `app/AppScope/app.json5`：`bundleName` 更新为 AGC 注册正式包名，`versionName` 去掉 `-beta`，`versionCode` 递增。
- [ ] `entry/src/main/resources/base/profile/main_pages.json`：Release Profile 不注册 `pages/ProbeDebugPage`。
- [ ] `SystemProbeService.ets` / `LinkFlowVpnExtensionAbility.ets`：所有自引用 bundleName 均通过 `this.context.abilityInfo.bundleName` 动态获取（无写死 `com.linkflow.harmonyos.probe` 逻辑依赖）。
- [ ] 全仓检索确认零明文凭据、零测试节点、零签名证书、零未脱敏设备标识。
- [ ] 在 HarmonyOS 7.0（API 26）真机完成：全新安装、从旧版加密迁移恢复、系统 VPN 首次授权、24h/72h 稳定性与低功耗基线复测。
