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

## 三、阶段二真机验证清单

在真机打开应用，滚动至 **“6. 阶段二：sing-box 核心集成与七态状态机”** 卡片：

| 测试序号 | 操作步骤 | 未编译 `libsingbox.so` 时预期（必须诚实） | 已编译放入 `libsingbox.so` 时预期 |
| --- | --- | --- | --- |
| **T1. 动态库 `dlopen` & `TLSDESC`** | 点击 **“探测 Native / 网卡”** | 显示 `Native SO: 未加载 (CORE_LIBRARY_UNAVAILABLE)`，`物理出站: WIFI(net=...)` | 显示 `Native SO: 已加载 (linkflow-singbox-bridge/...)`，`hilog` 中可见 `libsingbox.so dlopen + TLSDESC verification OK`，应用不闪退 |
| **T2. 防回环配置校验** | 保持 `Dry-Run` 开启，点击 **“校验 Stage 2 配置”** | 通过本地 Schema 校验（提示 `libsingbox 未加载`） | **通过 (ArkTS + libsingbox.so 双重校验)** |
| **T3. 真实 TUN fd 接入与 `Dry-Run` 核心启动** | 点击 **“启动 Stage 2 核心”** | 系统授权后先拿到 `tunFd`，随后 `NativeCoreAdapter.startCore` 报错，扩展**立即 `destroy()` 释放 TUN**，七态状态严格进入 **`FAILED`**（绝不伪造 `CONNECTED`） | 拿到真实 `tunFd >= 0`，`hilog` 显示 `sing-box core started (sessionId=..., tunFd=...)`，不出现 `2203002` 或回环断网 |
| **T4. 核心优雅停止与资源回收** | 点击 **“停止核心”** | 若处于 `FAILED` 则确认处于无连接态 | 日志先执行 `NativeCoreAdapter.stopCore` 退出 Go 实例，随后 `VpnConnection.destroy()` 回收 `tunFd`，七态恢复 `DISCONNECTED`，`netstat -r` 无残留路由 |
| **T5. 网络切换与断网恢复** | `libsingbox.so` 运行中执行 Wi-Fi → 5G → 飞行模式 → 恢复 Wi-Fi | 仅记录事件与计数 | `hilog` 显示扩展进程调用 `LF_NotifyNetworkChange`，`networkSwitchCount` 递增；飞行模式期间离线挂起、恢复联网后无需重启服务即可恢复 |
| **T6. 锁屏 15 分钟与指标导出** | 熄屏锁屏 15 分钟后解锁，点击 **“导出 Stage 2 脱敏遥测报告 (JSON)”** | 导出 `stage2_telemetry_sanitized.json` | 同左，报告中包含脱敏后的 7 态转换历史、五层诊断证据、`screen_off` 模式切换记录、`heapAllocBytes`、`numGoroutine` 与 `ProtectSuccess` 计数 |
| **T7. 通知栏连接卡片与权限降级** | 启动阶段二会话并锁屏观察通知，随后在系统设置关闭通知权限复测 | 未加载 `.so` 时显示 `连接失败` 卡片后可从应用控制停止 | 显示 `已连接 / 时长 / ↑↓ 速率`（绝不出现服务器/凭据），点击 `断开`/`重连` 真实触发状态机切换；关闭通知权限后应用内控制仍可用 |

---

## 四、测试完成后脱敏归档与对照记录（对齐 [stability-acceptance.md](stability-acceptance.md)）

1. 通过 HDC 拉取并检查导出文件：
   - `stage1_report_sanitized.json`
   - `stage2_telemetry_sanitized.json`
2. 人工复核并剔除任何真实设备标识、原始日志文件与公网 IP 后，复制 [device_evidence_template.json](../tests/stage2/device_evidence_template.json) 填入本轮脱敏结果并另存新报告（例如 `docs/stage2-device-test-report.md`）。若同步执行 ClashBox 同机对照，确保每次仅开启一个 VPN 并在模板中记录真实可对齐条件。
3. 核查 `git status` 严禁包含 `app/build-profile.json5` 中的本地 `signingConfigs`、任何 `.p12`/`.cer`/`.p7b` 证书、或 `app/entry/libs/` 下的本地 `.so`。
