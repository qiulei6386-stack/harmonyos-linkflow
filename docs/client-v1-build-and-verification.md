# LinkFlow v1 正式客户端构建、启动与真机验证手册

本手册面向 **HarmonyOS 7.0（API 26）** 与 **DevEco Studio 26.0.0 Release**，用于本地编译、签名安装以及验证正式客户端的第一版日常主流程与第四轮边界修复。

> [!IMPORTANT]
> 本仓库不保存签名证书、密钥、签名配置或任何真实节点/订阅凭据。`app/AppScope/app.json5` 保留 `bundleName: "com.linkflow.harmonyos.probe"` 以便复用现有本地调试签名配置，同时桌面显示名称已更新为 **`LinkFlow`**。

## 1. 正式入口与隔离调试入口

- **正式客户端入口**：`app/entry/src/main/ets/pages/Index.ets`（由 `EntryAbility.ets` 加载）
  - 底部常驻四个一级标签：`首页`、`配置`、`分流`、`设置`。
  - 六大真实界面：
    1. `ui/HomeTabView.ets`：首页（品牌栏、首次空态引导、七态大圆连接按钮、真实验证层级标签、连接时长、当前节点与分流范围卡、真实收发流量卡、低功耗快捷开关）。
    2. `ui/ProfilesTabView.ets`：连接配置（搜索、排序、已保存订阅源管理、单选列表、重命名/删除、四模式导入与校验预览面板）。
    3. `ui/SplitTunnelTabView.ets`：应用分流（仅所选 / 绕过所选 / 全量模式切换、扩大范围显式授权确认卡、六大预设分类、收藏、搜索、手动添加鸿蒙 `bundleName`、显式“未验证”标注）。
    4. `ui/TrafficStatsView.ets`：流量统计（按日 / 按周切换、日期翻页、ArkUI `Canvas` 双曲线流量趋势图、无数据真实空态、真实会话历史）。
    5. `ui/SettingsTabView.ets`：后台与省电（允许后台运行、低功耗模式、网络切换时自动重连、运行诊断摘要、通知状态、合规说明）。
    6. `ui/DiagnosticsLogView.ets`：诊断日志（全部 / 连接状态 / 网络切换 / 电池测试过滤、脱敏时间线、匿名诊断报告导出与脱敏预览）。
- **隔离工程探针入口**：`app/entry/src/main/ets/pages/ProbeDebugPage.ets`
  - 仅当 `bundleManager.getBundleInfoForSelfSync(...).appInfo.debug === true`（Debug 构建）时，才在“设置”底部显示离散入口；Release 构建中完全不可见。
  - 保留原有仅系统浏览器（`com.huawei.hmos.browser`）保护以及 Dry-Run / 基础探针关闭默认路由校验。

## 2. 本机编译与安装步骤

### 2.1 重新编译 ARM64 `libsingbox.so`（含第四轮 Go 核心修复与 `ohos-go` 19667c7 补丁）

```bash
export OHOS_GO_ROOT=/path/to/star4277-ohos-go-19667c7
export OHOS_NDK_HOME=/path/to/HarmonyOS/Sdk/26/native
bash scripts/build_libsingbox_ohos.sh
```

确认输出满足：
- `prepare_ohos_go_overlay.py` 校验 `ohos-go` 上游 commit `19667c7abfc332f848b5bd1f293e4aeb0e9991a9` 及补丁 SHA-256 通过。
- `verify_tlsdesc_elf.py` 确认产物为 AArch64 ELF 且无不兼容 TLSDESC 重定位。
- 产物已就位至 `app/entry/libs/arm64-v8a/libsingbox.so`（切勿将该二进制提交入库）。

### 2.2 在 DevEco Studio 26.0.0 Release 中构建并签名

1. 打开 `app/` 工程，确认 `compileSdkVersion` / `compatibleSdkVersion` / `targetSdkVersion` 为 `26.0.0`。
2. 在 DevEco Studio 本地 `Project Structure -> Signing Configs` 配置你自己的调试签名（切勿把修改后的 `build-profile.json5` 提交至 Git）。
3. 执行 `Clean Project` -> `Build Hap(s)`，安装至 HarmonyOS 7.0 真机。

## 3. 真机必测验收清单（当前环境无真机，以下均标注为待本地真机验证）

### A. 桌面呈现与冷启动恢复
- [ ] 桌面图标显示 LinkFlow 深色石墨科技蓝云链图标，名称为 **LinkFlow**，启动页为深色底 `#0B1018` + LinkFlow 图标。
- [ ] 首次启动无配置时显示空态与“+ 添加连接配置”引导，不自动弹出剪贴板读取提示。
- [ ] 分别测试单条 VLESS REALITY 链接、离线明文/Base64 订阅正文、主动输入 HTTPS 订阅地址导入：预览、去重、命名、搜索、排序、手动更新、删除均正常。
- [ ] 彻底杀死 LinkFlow 主界面后冷启动：已保存的配置列表、当前选中项、分流设置、省电设置均完整恢复；使用 `hdc` 检查沙箱 `files/linkflow_client/linkflow_profiles_v1.json`，确认**不含任何明文服务器域名/IP、UUID、密码、REALITY 公钥、Short ID 或订阅 URL**（全部受 `@kit.AssetStoreKit` 保护）。

### B. 主流程联网、分流边界与安全切换
- [ ] 初始默认分流为“仅所选应用 · 华为系统浏览器”，首页点击大圆按钮一键授权并连接，真实打开系统浏览器访问非缓存网页成功，且首页流量卡同步增长、连接时长开始计时。
- [ ] 取消系统 VPN 授权时，首页进入“需用户操作”并展示清晰提示，绝不伪造已连接。
- [ ] 在“分流”页取消勾选全部应用（白名单为空）时，点击连接被明确拒绝并提示“严禁静默转为全量模式”。
- [ ] 新增手动应用或切至“绕过所选 / 全量模式”时，必须点击“确认授权此范围”后方可连接；扩大范围前后均符合预期。
- [ ] 连接状态下在“配置”页切换至无效节点或握手失败节点，验证能安全断开旧会话并在新节点失败后自动回滚至原可用节点；若用户取消授权则绝不自动回滚拉起。

### C. 独立扩展同步、通知操作与后台设置
- [ ] 保持连接时划掉 LinkFlow UI 进程后重新打开：首页自动对齐运行中的扩展状态与真实流量/时长，不重启隧道。
- [ ] 从通知栏点击“断开”后界面与扩展均恢复 `DISCONNECTED`；停止、撤权或进入 L4 终止故障后，网络切换或重开界面均**不会**自动拉起隧道。
- [ ] 在“设置”页关闭“允许后台运行”后退至后台，验证连接安全断开；重新开启后退后台可维持独立 VPN 扩展转发。
- [ ] 切换“低功耗模式”与“网络切换时自动重连”，确认运行状态与诊断日志有真实记录。
- [ ] 在“诊断日志”页执行“导出匿名诊断信息”，确认生成沙箱脱敏文件且预览中不含任何敏感字段。

### D. 第四轮边界修复真机复测
- [ ] 执行切网（Wi-Fi ↔ 蜂窝 / 飞行模式）并观察隔离调试页（仅 Debug 构建）中的 `connectionLifecycle` 关闭归因统计：确认离线/切网/停核关闭归因至 `offline` / `networkReset` / `coreStop`，不再全部落入 `normal`。
- [ ] 锁屏期间先发起持续下载/音频流（进入 `SCREEN_OFF_ACTIVE_TRAFFIC` / `screen_off_active`），传输结束后静置观察，确认自动事件驱动降档至 `SCREEN_OFF_IDLE` / `screen_off`（28 MiB / GOGC 25）且无高频唤醒。
