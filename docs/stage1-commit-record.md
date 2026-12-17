# 阶段一提交与验证记录（Stage 1 Commit Record）

- **目标分支**：`develop`（基于 `main` 创建，未改动 `main`）
- **提交日期**：2026-12-17
- **阶段目标**：HarmonyOS 7.0（API 26）官方 API、权限、开源核心评估、最小探针工程与真机验收手册

---

## 一、测试与校验环境

- **当前执行环境**：远程 Linux 开发容器（Ubuntu 24.04）
  - Python：`3.12.16`
  - Node.js：`v22.23.5`
  - **缺失工具与硬件**：当前云端环境中**未安装 DevEco Studio 26.0.0 Release / HarmonyOS 7.0 SDK（`hvigorw`、`ohpm`、`hdc`）**，且**未连接 HarmonyOS 7.0 真机设备**。

---

## 二、阶段一已完成验证项

1. **官方文档与 API 26 规范核对**：
   - 核实 HarmonyOS 7.0 对应 API 26.0.0，工程需统一使用字符串格式 SDK 版本（`"26.0.0"`）与 `modelVersion >= "6.0.0"`。
   - 核实 `VpnExtensionAbility`（Stage 模型、`type: "vpn"`）、`vpnExtension` 接口生命周期、`protectProcessNet()`（API 22+）、错误码表（`2200001`–`2200003`、`2203001`、`2203002`、`2203004`），以及 `VpnConfig` 配额上限（API 23+ `trustedApplications`/`blockedApplications` 互斥且各自最多 256 个、`routes` 最多 10,000 条、`mtu` `[576, 1500]`）。
   - 核实已安装应用列表对普通三方应用的限制（`GET_BUNDLE_INFO_PRIVILEGED` 不向普通应用开放），确立“独立可更新分类预设库 + 搜索/收藏 + 手动输入 `bundleName` + 有限 `canOpenLink` + 明确 `unverified` 标注”的合规方案。
   - 核实后台生命周期边界（不可滥用 `DATA_TRANSFER`、静音音频等违规保活，UI 离屏立即停止轮询）与 `@ohos.net.connection` 网络切换回调机制。
2. **静态结构、资源、ArkTS 严格性及安全合规检查**（`python3 scripts/verify_stage1.py`）：
   - 通过结果：12 个 `.json` / `.json5` 文件解析通过；`app/build-profile.json5` 与 `app/build-profile.example.json5` 保持无签名模板（`signingConfigs: []`）；全部 `$string`/`$color`/`$media`/`$profile` 引用闭环且 PNG 魔数合法；9 个 `.ets` 文件无 `any` / `unknown` / `for..in` 陷阱；零私钥/证书/订阅凭据泄漏。
3. **纯 ArkTS 核心逻辑单元测试**（`node --test tests/stage1/stage1_logic.test.mjs`）：
   - 通过结果：**7/7 测试用例、4/4 测试套件全部通过（0 失败）**，直接转译运行 `ProbeModels.ets`、`Sanitizer.ets`、`VpnConfigRules.ets`、`PresetCatalog.ets` 验证脱敏规则、包名校验、白/黑名单互斥、256 上限、MTU 边界、7 态转换保护及预设库未验证标记。

---

## 三、待真机实测验证项（需本地 DevEco Studio 26.0.0 + HarmonyOS 7.0 手机）

以下项目已在 `app/` 探针工程与 [stage1-device-test-runbook.md](stage1-device-test-runbook.md) 中准备就绪，**尚待在真机运行并回填真实证据**（不可提前伪造状态）：

1. DevEco Studio 26.0.0 本地调试签名编译 HAP 并在 HarmonyOS 7.0 手机安装运行；
2. 首次 VPN 授权弹窗“拒绝 (`ACTION_REQUIRED`)”与“同意”分支实测；
3. `LinkFlowVpnExtensionAbility` 内 `protectProcessNet()` 与 `VpnConnection.create(vpnConfig)` 返回真实 `tunFd >= 0`、`hdc shell netstat -r` 路由核对、以及 `destroy()` 清理验证；
4. `VpnConfig.trustedApplications` / `blockedApplications` 在真机对真实鸿蒙应用的分流实测；
5. Wi-Fi ↔ 5G 切换及开关飞行模式下的 `NetConnection` 事件时序捕获；
6. 锁屏熄屏 15 分钟后台存活、`hiAppEvent` 事件及初始电量/温升基线采样。

---

## 四、已知问题与平台限制

1. 普通三方应用无法获取设备全量已安装应用列表；预设应用库中涉及海外/未核实应用（如 ChatGPT、Gemini、Google 地图、Google 相册、YouTube）当前保留 `unverified` 与空 `bundleName`，严禁直接套用 Android 包名。
2. `sing-box`、`Xray-core`、`mihomo` 等 Go 网络核心并非原生支持官方上游 Go 编译，跨端构建须解决 OpenHarmony musl `dlopen` TLS（`TLSDESC`）工具链问题与许可证合规问题（见 [stage1-core-evaluation.md](stage1-core-evaluation.md)）。
3. 阶段一探针 UI 刻意将 `TUN_PROBE_ACTIVE` 与 `ConnectionState.DISCONNECTED` 区分展示，绝不把创建虚拟网卡冒充为真实可用网络连接。

---

## 五、下一阶段任务（进入阶段二前需确认）

1. 在本地使用 [stage1-device-test-runbook.md](stage1-device-test-runbook.md) 完成 6 项真机探针实测，并将脱敏报告与截图证据补充归档；
2. 拍板阶段二核心技术路线与许可证边界：
   - **路线 A**：`sing-box`（`GPL-3.0-or-later`）+ OpenHarmony Go TLSDESC 可审计构建链；
   - **路线 B**：`Xray-core`（`MPL-2.0`）+ `hev-socks5-tunnel`（`MIT`）；
3. 启动 **阶段二（核心连接与状态管理）**：实现独立核心桥接、7 态完整状态机、真机可用性探测（仅真实可用时标记“已连接”）、锁屏/断网/切换重连与凭据脱敏。
