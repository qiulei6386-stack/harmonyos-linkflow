# 阶段一：HarmonyOS 7.0 真机验证操作手册（Runbook）

本手册用于在具备 **DevEco Studio 26.0.0 Release** 与 **HarmonyOS 7.0（API 26）真机** 的本地环境中，编译、签名、安装并执行阶段一探针工程（`app/`），以补齐云端环境无法触达的真机实证数据。

> [!WARNING]
> **提交前安全红线**：本地调试签名产生的 `signingConfigs`、证书文件（`.p12`/`.p7b`/`.cer`）、密钥口令、真机账号信息及抓包里的公网 IP/设备序列号，**绝对禁止提交到 Git 仓库或原样贴入文档/截图**。`.gitignore` 已屏蔽证书与常见配置，但修改 `app/build-profile.json5` 后仍须在 `git diff` 中核查并还原未签名模板。

---

## 一、环境准备与编译签名（本地工作站）

1. **安装工具链**：
   - 安装 **DevEco Studio 26.0.0 Release**（内含 HarmonyOS 7.0 / API 26 SDK、Ohpm 与 Hvigor）。
   - 准备一台已升级至 **HarmonyOS 7.0** 的真机（关闭访客模式，使用机主账户；开启“开发者选项 -> USB 调试”并通过 USB 或无线连接 `hdc`）。
2. **打开与签名工程**：
   - 使用 DevEco Studio 打开仓库下的 `app/` 目录。
   - 等待 `ohpm` 与 `hvigor` 同步完成（`modelVersion: "6.0.0"`）。
   - 点击 `File -> Project Structure -> Signing Configs`，勾选 **Automatically generate signature** 登录华为开发者账号生成本机调试签名（仅保存在本机，切勿将签名配置提交至 Git）。
3. **命令行构建与安装校验（可选）**：
   ```bash
   # 在 app/ 目录下（使用 DevEco Studio 自带或已配置的 hvigorw / hdc）
   hvigorw assembleHap --mode module -p product=default -p buildMode=debug --no-daemon
   hdc list targets
   hdc install entry/build/default/outputs/default/entry-default-signed.hap
   ```

---

## 二、真机六项可行性测试步骤

打开真机桌面上的 **LinkFlow Probe**，按顺序执行并记录结果（同步建议开启终端抓取日志）：

```bash
# 终端实时抓取 LinkFlow 全部域日志（测试完成后立即 Ctrl+C 并手动脱敏）
hdc shell hilog -D 0xD001 > stage1_hilog_raw.log
# 若按 tag 筛选，请同时包含：LinkFlowProbeSvc,LinkFlowVpnExt,LinkFlowEntry,LinkFlowProbe
```

### 测试 1：用户授权拒绝与同意流程
1. 点击界面 **“启动 VPN 探针”**（首次安装应弹出系统 VPN 连接授权弹窗）。
2. **分支 A（拒绝授权）**：点击系统弹窗中的“取消/拒绝”。
   - **预期验证**：`onAuthorizationResult(false)` 被触发，状态显示 `ACTION_REQUIRED（需用户授权）`，不会死循环弹窗。
3. **分支 B（同意授权）**：再次点击 **“启动 VPN 探针”** 并点击“确定/信任”。
   - **预期验证**：`onAuthorizationResult(true)` 触发，系统拉起 `LinkFlowVpnExtensionAbility.onCreate()`。

### 测试 2：`VpnExtensionAbility` 建隧、`protectProcessNet()` 与路由检查
1. 观察 UI 显示的 TUN 状态卡片：
   - 记录实际返回的 `tunFd`（必须为 `>= 0` 的整数，如失败记录完整错误码，例如 `2200003` / `2203001` / `2203002`）。
   - 记录 `protectProcessNet()` 返回状态（成功或错误码）。
   - 核对状态栏是否出现系统 VPN 钥匙图标，且 UI 明确标识为 **`TUN_PROBE_ACTIVE（阶段一探针，未接代理核心）`**。
2. 在 PC 终端查看当前路由表与网络接口（用于核对 TUN 网卡创建与后续阶段二防泄漏参考）：
   ```bash
   hdc shell netstat -r
   ```
3. 点击 **“停止 VPN 探针”**，验证 `onDestroy()` / `stopVpnExtensionAbility()` 与系统 `BEARER_VPN` 检查完成后，状态恢复 **`IDLE / DISCONNECTED`** 且 **`tunFd = -1`**（保留 `上次回收 fd` 仅用于审计）；连续启停 2–3 次，验证不会出现 `2203002`（残留冲突）或旧回调覆盖新状态。

### 测试 3：按应用分流（`trustedApplications` / `blockedApplications`）
1. 在“按应用分流验证”区，切换为 **白名单（`trustedApplications`）**，手动输入一台真机上已确认的浏览器/测试应用真实 `bundleName`（需先用合法开发调试方式确认该应用的真实 `bundleName`，例如 `hdc shell bm dump -n <bundleName>` 仅用于受权测试机核对，不可打包进正式应用权限）。
2. 启动探针，观察 `create(vpnConfig)` 是否成功返回 `fd >= 0`；再测试切换为 **黑名单（`blockedApplications`）** 并重启探针验证无参数报错 `2200001`。
3. 故意输入非法包名或超限测试校验逻辑是否前端拦截。

### 测试 4：应用列表可见性与 `canOpenLink` 验证
1. 点击 **“运行应用可见性探针”**。
2. 记录 `bundleManager.getBundleInfoForSelf` 返回的自身包信息（`AVAILABLE`）。
3. 记录以下三项 `bundleManager.canOpenLink` 检查及分类结果：
   - `https://example.com`（标准 HTTPS 链接，`OPENABLE` / `NOT_OPENABLE`）
   - `mailto://`（HarmonyOS `scheme://` 规范格式，`OPENABLE` 或 `NOT_OPENABLE`）
   - `mailto:test@example.com`（格式诊断项：若抛出 `17700055`，必须归类为 `INVALID_LINK_FORMAT`，不得误判为“应用未安装”）
4. 确认文档结论：普通第三方应用无法调用全量包列表查询，预设列表中的未验证应用必须保留 `unverified` 状态。

### 测试 5：Wi-Fi ↔ 蜂窝网络切换监听
1. 保持阶段一探针启动（或仅开启网络监听），在手机上执行：
   - Wi-Fi 开启 -> 关闭 Wi-Fi 切换为 5G/LTE -> 重新开启 Wi-Fi -> 开关飞行模式。
2. 观察“网络切换事件”列表，记录 UI 侧与 `VpnExtensionAbility` 进程内分别捕获到的 `netAvailable`、`netCapabilitiesChange`、`netLost`、`netUnavailable` 事件时序与载体类型（`WIFI` / `CELLULAR`）。

### 测试 6：锁屏与后台生命周期及电量温度采样
1. 点击 **“刷新设备与电源采样”**，记录起始电量 `batterySOC`、电池温度、`power.getPowerMode()`。
2. 保持探针在后台运行，熄屏锁屏 15 分钟后再解锁回到前台。
3. 观察：
   - 切回前台时探针是否仍存活或是否收到了系统 `onDestroy` / `hiAppEvent` 终止事件；
   - UI 处于后台期间日志中不应出现 UI 定时器持续轮询记录；
   - 导出报告检查结果。

---

## 三、导出脱敏报告与真机证据回填

1. 在界面点击 **“导出脱敏验证报告”**，界面会显示沙箱输出路径（位于应用私有目录 `filesDir/stage1_probe/stage1_report_sanitized.json`）。
2. 通过 `hdc` 拉取（若为 debug 可调试包，可使用 `hdc shell` 配合应用调试能力读取沙箱或导出到受权共享目录后拉取；切记拉取后人工复核脱敏）：
   ```bash
   # 示例：查看导出文件内容后脱敏保存至 tests/stage1/device_evidence_template.json 对应记录
   ```
3. **截图与日志脱敏检查清单（提交前必查）**：
   - [ ] 无真实订阅 URL、节点 IP/域名、端口或密码；
   - [ ] 无调试签名证书路径、指纹或开发者账号信息；
   - [ ] 无手机 IMEI / UDID / 手机号 / 真实 Wi-Fi SSID；
   - [ ] `git diff` 中 `app/build-profile.json5` 仍保持 `"signingConfigs": []`。

---

## 四、真机实测结果填写模板（完成真机验证后填入）

| 检查项 | 测试机型 / 系统版本 | 实测结果（通过 / 失败 / 受限） | 实测值 / 错误码 | 异常现象与备注 |
| --- | --- | --- | --- | --- |
| 1. 用户授权拒绝 & 同意 | 待填 | 待填 | - | - |
| 2. `VpnExtensionAbility.create()` & `protectProcessNet()` | 待填 | 待填 | `fd = ?` | - |
| 3. `trustedApplications` / `blockedApplications` | 待填 | 待填 | - | - |
| 4. `getBundleInfoForSelf` & `canOpenLink` | 待填 | 待填 | - | - |
| 5. Wi-Fi ↔ 5G 切换事件捕获 | 待填 | 待填 | - | - |
| 6. 锁屏 15 分钟后台留存与电源采样 | 待填 | 待填 | - | - |
