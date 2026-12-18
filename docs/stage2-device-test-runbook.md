# 下一轮本地 DevEco Studio 26.0.0 & HarmonyOS 7.0 真机测试操作手册（Runbook）

> **安全红线**：本地签名配置（`signingConfigs`）、证书（`.p12`/`.p7b`/`.cer`）、私钥、测试节点服务器地址/凭据、原始 `hilog` 及真实设备号，**绝对禁止提交到 Git 仓库**。  
> **归档纪律**：已存在的 [阶段一真机实测报告](stage1-device-test-report.md) 与 [证据文件](../tests/stage1/device_evidence.json) 为历史基线，禁止修改覆盖；本轮新测试请单独导出并脱敏归档为新报告文件。

---

## 一、阶段一遗留问题真机回归测试（优先验证）

在正式编入 `libsingbox.so` 前，建议先直接用 **DevEco Studio 26.0.0 Release** 编译当前 `app/`（CMake 将默认先编译 `liblinkflow_napi.so`，未放 `libsingbox.so` 时应用不会崩溃，且可用于先行回归阶段一修复）：

1. 打开 `app/` -> 在本地调试副本配置签名 -> `Build Hap(s)`，确认 **无 `FontWeight.SemiBold` 报错**、**无 `entry` 版本号告警**。
2. 安装至 HarmonyOS 7.0.0.115 真机并抓取日志：
   ```bash
   hdc shell hilog -D 0xD001 > stage2_round_hilog_raw.log
   ```
3. **回归项 A（VPN 停止状态恢复 + 并发写修复）**：
   - 点击 **“启动 VPN 探针”**，确认 `tunFd >= 0`。
   - 点击 **“停止 VPN 探针”**：
     - 检查界面状态是否在无延时等待的情况下恢复为 **`IDLE`**、`状态机镜像: DISCONNECTED`、**`TUN fd: 未建立 (-1)`**、`上次回收 fd: <原 fd>`；
     - 连续快速“启动 -> 停止 -> 启动 -> 停止” 3 次，确认不残留连接、不报 `2203002`、无旧回调覆盖新状态。
   - 在启动状态下切换 Wi-Fi ↔ 蜂窝，导出报告确认 UI 与扩展两侧关键网络事件均无丢失。
4. **回归项 B（应用可见性 `canOpenLink` 错误分级）**：
   - 点击 **“运行应用可见性探针”**，核对三项 `canOpenLink` 结果卡片：
     - `https://example.com` -> `OPENABLE`（或 `NOT_OPENABLE`）
     - `mailto://` -> `OPENABLE`（若无默认邮件客户端则为 `NOT_OPENABLE`）
     - `mailto:test@example.com` -> 若返回 `17700055`，界面明确显示 **`INVALID_LINK_FORMAT`** 及“不可误判为应用未安装”说明。

---

## 二、本地交叉编译 `sing-box` ARM64 动态库与 `TLSDESC` 验证

> 若需在本轮同时验证真实 `sing-box` 核心加载与 TUN fd 注入，请按以下步骤在本地工作站（macOS ARM64 / Linux x86_64）生成 `libsingbox.so`（已在 `.gitignore` 中排除，不会提交二进制到仓库）。

### 1. 准备 `ohos-go v1.26.5-beta1`

```bash
git clone https://github.com/star4277/ohos-go.git /tmp/ohos-go
cd /tmp/ohos-go
git checkout 19667c7abfc332f848b5bd1f293e4aeb0e9991a9
cd src && ./make.bash   # Windows 请用 make.bat；完成后得到 /tmp/ohos-go/bin/go
```

核对目标工具链支持 OpenHarmony：
```bash
/tmp/ohos-go/bin/go tool dist list | grep openharmony
# 应输出 openharmony/arm64 等目标
```

### 2. 编译并验证 `libsingbox.so`

设置本地 DevEco Studio 自带 NDK 路径后执行仓库构建脚本（默认联网拉取锁定的 `sing-box v1.14.9` `45705f2fd5aaece9b64ee55802b5ec04e658c6a0`）：

```bash
# macOS 示例路径，请按实际 DevEco Studio SDK 路径调整
export OHOS_NDK_HOME="$HOME/Library/OpenHarmony/Sdk/20/native" # 或 DevEcoSDK/default/openharmony/native
export OHOS_GO_BIN="/tmp/ohos-go/bin/go"

bash scripts/build_libsingbox_ohos.sh
```

脚本会自动产出 `app/entry/libs/arm64-v8a/libsingbox.so` 并运行 `python3 scripts/verify_tlsdesc_elf.py` 检查：
- `e_machine == EM_AARCH64`
- `DF_STATIC_TLS == False`、`R_AARCH64_TLS_TPREL64 == 0`（确认已使用 **TLSDESC**，避免 musl `dlopen` 崩溃）
- 全部 10 个 `LF_*` 导出符号齐全。

### 3. 在 DevEco Studio 重新编译带原生双 `.so` 的调试包

1. 点击 DevEco Studio `Build -> Refresh Project` 与 `Build -> Clean Project`，确保 Hvigor 将 `app/entry/libs/arm64-v8a/libsingbox.so` 与 CMake 编译产物 `liblinkflow_napi.so` 一并打包入 `arm64-v8a` 目录。
2. 生成本地调试包并安装真机：
   ```bash
   hdc install entry/build/default/outputs/default/entry-default-signed.hap
   ```

---

## 三、阶段二功能与假连接防御真机验证（`T1–T8`）

在真机打开应用，滚动至 **“6. 阶段二：sing-box 核心集成与七态状态机”** 卡片（背景分析见 [clashbox-funbox-stability-research.md](clashbox-funbox-stability-research.md)）：

| 测试序号 | 操作步骤 | 未编译 `libsingbox.so` 时预期（必须诚实） | 已编译放入 `libsingbox.so` 时预期 |
| --- | --- | --- | --- |
| **T1. 动态库 `dlopen` & `TLSDESC`** | 点击 **“探测 Native / 网卡”** | 显示 `Native SO: 未加载 (CORE_LIBRARY_UNAVAILABLE)`，`物理出站: WIFI(net=...)` | 显示 `Native SO: 已加载 (linkflow-singbox-bridge/...)`，`hilog` 中可见 `libsingbox.so dlopen + TLSDESC verification OK`，应用不闪退 |
| **T2. 防回环与 MTU 一致性校验** | 保持 `Dry-Run` 开启，点击 **“校验 Stage 2 配置”** | 通过本地 Schema/MTU/防回环校验（提示 `libsingbox 未加载`） | **通过 (ArkTS + MTU + `libsingbox.so` 校验)** |
| **T3. 真实 TUN fd 接入与启动** | 点击 **“启动 Stage 2 核心”** | 授权后拿到 `tunFd` 随即 Fail-Closed **立即 `destroy()` 释放 TUN**，进入 `FAILED` | 拿到真实 `tunFd >= 0`，`hilog` 显示 `sing-box core started (tunFd=..., mtu=1400)`；此时健康判定为 `TUN_ACTIVE_E2E_UNVERIFIED` |
| **T4. 优雅停止与串行回收** | 点击 **“停止核心”**，再快速连续启停 2 次 | 确认无连接与残留 `tunFd` | 先 `NativeCoreAdapter.stopCore` 再 `VpnConnection.destroy()`，七态恢复 `DISCONNECTED`，`netstat -r` 无残留路由、FD 无持续上涨 |
| **T5. 网络切换与断网恢复** | `libsingbox.so` 运行中执行 Wi-Fi ↔ 5G ↔ 飞行模式 ↔ 恢复 Wi-Fi | 仅记录网络事件 | `hilog` 显示调用 `LF_NotifyNetworkChange` + 物理网卡缓存失效刷新；飞行模式期间零唤醒挂起，复网后自动恢复并记录 `recoveryDurationsMs` |
| **T6. 15 分钟基础烟测（非长稳替代）** | 熄屏锁屏 15 分钟后解锁，点击导出 Stage 2 遥测 JSON | 仅核对启停与采样钩子 | **仅作基础检查**，不可作为过夜或全天稳定结论；确认含 `openFdCount`、`tunRxDrops/tunTxDrops` 与五层证据 |
| **T7. 合规通知栏状态卡片** | 启动会话，下拉查看通知栏，测试 **`断开`** / **`重连`**，并关闭通知权限复测 | 显示对应真实状态卡片 | 卡片展示 **状态、时长、实时 `↑↓` 速度、累计流量**（锁屏绝不露服务器/凭据），点击按钮触发真实启停；熄屏无刷屏刷新；关权限后降级应用内控制 |
| **T8. 假连接识别与五层诊断** | 输入用户授权的测试 URL（`https://...`），点击 **“验证端到端(防假连接)”**；再模拟构造失效节点/断流后验证 | 显示物理网络状态与核验说明 | 正常时状态升格为 `HEALTHY_VERIFIED`；模拟假连接时识别 `SUSPECTED_FAKE_CONNECTION`（区别于 `TARGET_ERROR` / `OFFLINE_PHYSICAL`），**不回退直连**，先发 `RESET_NETWORK` 并在预算内触发有界恢复 |

---

## 四、正式稳定性长测与 ClashBox 同机对照（2h / 8h / 24h / 48h / 72h）

> 严格执行 [stability-acceptance.md](stability-acceptance.md)：长测前先用应经隧道的第三方 App 完成非缓存请求，**拔掉 USB、脱离调试器**；测试期间不要频繁手动打开 LinkFlow。

1. **五档正式长测矩阵（每档须分别测“完全空闲”与“持续实际使用”）**：
   - **2 小时 / 8 小时（整夜锁屏） / 24 小时（全天+过夜）/ 48 小时 / 72 小时**：
     - **完全空闲场景**：锁屏期间 **严禁定时脚本或人为探测维持连接**；解锁后 **不点通知、不重开 LinkFlow**，直接打开第三方 App 发起首个非缓存请求，记录首次结果与耗时（若失败须如实保留再观测恢复）。
     - **持续实际使用场景**：以固定合法业务负载运行，对照 `tunForwarding` 增量、丢包与端到端成败。
2. **ClashBox 同机对照（同条件六维指标）**：
   - 在同一台鸿蒙设备、同一网络与分流范围内轮换启用 **LinkFlow（正常 / 低功耗模式）** 与 **ClashBox（1.7.4 或对照版）**（每次仅启用一个 VPN），记录 **非计划断流次数、恢复耗时、电量消耗（%/h）、平均/峰值内存、CPU 使用率及设备温升**，无法对齐条件须明确注明。
3. **脱敏归档清单**：
   - 复制 [tests/stage2/device_evidence_template.json](../tests/stage2/device_evidence_template.json) 填写各档真实测量数据后另存新报告（如 `docs/stage2-device-test-report.md`）；
   - 核查 `git status` 严禁包含 `app/build-profile.json5` 中的本地 `signingConfigs`、任何 `.p12`/`.cer`/`.p7b` 证书或 `app/entry/libs/` 下的 `.so`。

