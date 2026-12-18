# 下一轮本地 DevEco Studio 26.0.0 & HarmonyOS 7.0 真机测试操作手册（Runbook）

> **安全红线**：本地签名配置（`signingConfigs`）、证书（`.p12`/`.p7b`/`.cer`）、私钥、测试节点服务器地址/凭据、原始 `hilog` 及真实设备号，**绝对禁止提交到 Git 仓库**。  
> **归档纪律**：已存在的 [阶段一真机实测报告](stage1-device-test-report.md)、[阶段一证据](../tests/stage1/device_evidence.json)、[需求基线](requirements-baseline.md)、[稳定性验收标准](stability-acceptance.md) 与 [后台稳定性研究报告](stage2-background-stability-and-power.md) 均为锁定文档，禁止覆盖修改；本轮新测试请单独导出并脱敏归档为新报告文件。

---

## 一、阶段一遗留问题真机回归测试（优先验证）

在正式编入 `libsingbox.so` 前，建议先直接用 **DevEco Studio 26.0.0 Release** 编译当前 `app/`（CMake 默认先编译 `liblinkflow_napi.so`，未放 `libsingbox.so` 时应用 fail-closed 不崩溃，可先行回归阶段一修复与 ArkTS 编译兼容性）：

1. 打开 `app/` -> 在本地调试副本配置签名 -> `Build Hap(s)`，确认 **无 `FontWeight.SemiBold` 报错**、**无 ArkTS `Record<>` 或 API 26 签名报错**。
2. 安装至 HarmonyOS 7.0.0.115 真机并抓取日志：
   ```bash
   hdc shell hilog -D 0xD001 > stage2_round_hilog_raw.log
   ```
3. **回归项 A（VPN 停止状态恢复 + 并发写修复）**：
   - 点击 **“启动 VPN 探针”**，确认 `tunFd >= 0`；点击 **“停止 VPN 探针”**，核对无固定延时即恢复 `IDLE` / `DISCONNECTED` / `tunFd = -1`。
   - 连续快速“启动 -> 停止” 3 次，确认不残留连接、不报 `2203002`、无旧回调覆盖新状态。
4. **回归项 B（应用可见性 `canOpenLink` 错误分级）**：
   - 点击 **“运行应用可见性探针”**，核对 `https://example.com`、`mailto://`、`mailto:test@example.com`（返回 `17700055` 时显示 `INVALID_LINK_FORMAT`，不得误判为未安装）。

---

## 二、本地交叉编译 `sing-box` ARM64 动态库与 `TLSDESC` 验证

> 如需本轮同步验证真实 `sing-box v1.14.9` 核心加载、TUN 转发与长稳功耗，请先在本地工作站（macOS ARM64 / Linux x86_64）生成 `libsingbox.so`（已纳入 `.gitignore`，严禁提交 `.so` 到 Git）。

### 1. 准备 `ohos-go v1.26.5-beta1`

```bash
git clone https://github.com/star4277/ohos-go.git /tmp/ohos-go
cd /tmp/ohos-go
git checkout 19667c7abfc332f848b5bd1f293e4aeb0e9991a9
cd src && ./make.bash   # Windows 请用 make.bat；完成后得到 /tmp/ohos-go/bin/go
/tmp/ohos-go/bin/go tool dist list | grep openharmony
```

### 2. 编译并验证 `libsingbox.so`

```bash
export OHOS_NDK_HOME="$HOME/Library/OpenHarmony/Sdk/20/native" # 按本地 DevEco SDK 实际路径调整
export OHOS_GO_BIN="/tmp/ohos-go/bin/go"

bash scripts/build_libsingbox_ohos.sh
```

脚本自动产出 `app/entry/libs/arm64-v8a/libsingbox.so` 并调用 `python3 scripts/verify_tlsdesc_elf.py` 校验 `EM_AARCH64`、`DF_STATIC_TLS == False`、`R_AARCH64_TLS_TPREL64 == 0` 及全部 10 个 `LF_*` 符号。随后在 DevEco Studio 执行 `Refresh Project -> Clean Project -> Build Hap(s)` 并 `hdc install`。

---

## 三、阶段二核心功能与防假连接验收（`T1–T8`）

| 测试序号 | 操作步骤 | 未编入 `libsingbox.so` 时预期 | 已编入 `libsingbox.so` 时预期 |
| --- | --- | --- | --- |
| **T1. 动态库 `dlopen` & `TLSDESC`** | 点击 **“探测 Native / 网卡”** | 显示 `Native SO: 未加载 (CORE_LIBRARY_UNAVAILABLE)` | 显示 `Native SO: 已加载`，`hilog` 见 `TLSDESC verification OK`，应用无闪退 |
| **T2. 本地授权配置与防回环校验** | 先测 Dry-Run 校验，再关闭 Dry-Run 输入本地已授权测试节点保存草稿并校验 | 通过本地 Schema/MTU/防回环校验 | **通过 (ArkTS + MTU + `libsingbox.so` 校验)**；且草稿不出现在任何日志或导出报告中 |
| **T3. 真实 TUN fd 接入与 7 阶段核验** | 点击 **“启动 Stage 2 核心”** | 拿到 `tunFd` 后 Fail-Closed 立即 `destroy()` 并进入 `FAILED` | 拿到 `tunFd >= 0`，核心启动后处于 **核心已就绪 (`CORE_READY`)**，**绝不提前显示 `真实连接可用`**；45s 内若无响应由连接 watchdog 安全超时中止 |
| **T4. 优雅停止与串行回收** | 点击 **“停止核心”** 并快速启停 2 次 | 无残留连接与 `tunFd` | 先 `stopCore` 再 `destroy()`，状态恢复 `DISCONNECTED`，`netstat -r` 无残留路由、无参数重启守卫阻止误复活 |
| **T5. 网络切换、149ms 突发去重与断网零拨号** | 执行 Wi-Fi ↔ 5G ↔ 飞行模式 ↔ 恢复 | 仅记录网络事件 | `网络重置` 显示 `原始 >= 接口硬切换`、`路由软重置` 与 `接口硬切换` 独立计数；飞行模式期间 `离线拦拨` 阻止无效拨号且无重试风暴，复网后单次自动恢复 |
| **T6. 4 级分级恢复与假连接防御** | ① 在非默认路由或绕过本应用时点验证；② 启用默认路由后用第三方 App / 授权 URL 验证；③ 构造上游断流 | 按物理网络状态如实反馈 | ① 无 TUN 增量时严格判 **`CHANNEL_BYPASSED`**（防 `protectProcessNet` 假阳性）；② 有真实双向 TUN 增量才升格 **`真实连接可用`**；③ 模拟断流按 `L1 -> L2(复用 tunFd) -> L3(最多1次 TUN 重建) -> L4` 执行，不回退直连 |
| **T7. 合规通知栏状态卡片** | 下拉查看通知，测试 `断开` / `重连` / 点击返回应用，并测关权限降级 | 展示对应真实状态 | 展示 **状态+核验阶段、时长、真实 `↑↓` 速度（未获数据显 `暂无数据`）、累计流量**；锁屏不泄密且不周期刷屏；按钮真实联动 |
| **T8. 15 分钟锁屏烟测（基础检查）** | 锁屏 15 分钟后解锁并导出 Stage 2 脱敏报告 | 仅核对启停与采样 | **仅作基础检查**，核对 `Go 功耗/GC`、`开销归因(心跳=0/自动测速=0)`、`IO 统计`、`LastExit` 与 `APP_KILLED` 字段完整 |

---

## 四、6 项进程生命周期真机专项验证（`L1–L6`）

> 华为不同官方文档对宿主退出后 `VpnExtensionAbility` 的生命周期描述存在差异，必须逐项在 HarmonyOS 7.0 真机实测记录实际系统行为，填入 `tests/stage2/device_evidence_template.json` 的 `lifecycleScenarios` 字段。

| 场景编号 | 真机操作步骤 | 必测核对项（使用纳入隧道的第三方 App 验证） |
| --- | --- | --- |
| **L1. UI 页面隐藏 (`ui_hidden`)** | 连接成功后按 Home 键切到浏览器/微信（保持亮屏） | ① 第三方 App 正常联网；② 扩展进程 `PowerPolicy` 保持 `BACKGROUND_ACTIVE (normal)`、内存维持基准 `40 MiB`；③ UI 定时器停止刷新 |
| **L2. UI 进入后台 (`ui_background`)** | 保持其他应用前台使用 10 分钟后返回 LinkFlow | ① 期间无断流；② 返回前台通过 `CommonEvent` 自动重订阅并核对快照无状态漂移 |
| **L3. UI 进程被冻结 (`ui_frozen`)** | 保持亮屏切出或锁屏至系统冻结 UI 进程（`hilog` / `hidumper` 观察） | ① UI 冻结期间第三方 App / 后台下载仍正常经隧道转发；② 解冻回前台自动恢复订阅与真实流量统计 |
| **L4. 启动 VPN 的宿主进程退出 (`launcher_process_exited`)** | 多任务划掉 LinkFlow 卡片（非系统“强行停止”） | **如实记录真机系统行为**：VPN 图标与 `VpnExtensionAbility` 是否继续存活？第三方 App 非缓存请求是否仍经隧道？若被系统联动终止，记录 `LastExit` / `APP_KILLED` 时间与原因 |
| **L5. VPN 扩展进程被系统回收 (`vpn_extension_reclaimed`)** | 在系统内存压力下或长期后台观察到 `VpnExtensionAbility` 退出 | 记录 `APP_KILLED` 的 **`occurredAtMs`（真实发生时间）与 `receivedAtMs`（下次收到时间）**、重连恢复是否受限执行及人工干预次数 |
| **L6. 用户主动强行停止 (`user_force_stopped`)** | 在系统设置 -> 应用管理点击“强行停止” LinkFlow | 确认 VPN 彻底断开、无残留路由、且 **绝不后台静默拉起或违背用户意图自动恢复** |

---

## 五、短时可控功耗与 Go 内存 A/B 实验（DevEco Profiler Energy）

在进入 2h–72h 拔线长测前，先利用 **DevEco Studio Profiler -> Energy / Memory** 完成三组 15–30 分钟可控短时 A/B 实测，以数据确定最终默认参数：

1. **A1. Go 内存基准恢复与 `FreeOSMemory` 开关对比**：
   - 验证路径：`normal (40 MiB / GOGC 50)` -> 锁屏 5 分钟 `screen_off (28 MiB / GOGC 25)` -> 亮屏解锁恢复 `normal (40 MiB / GOGC 50)`；同样验证 `normal -> power_save (32 MiB / GOGC 30) -> normal`。
   - 切换界面开关 **“降档触发 FreeOSMemory”**（开启 `screen_off` vs 关闭 `screen_off:nofree`），对比 **GC 次数、`gcPauseTotalNs`、`gcCpuFraction`、常驻 RSS、CPU 占用、温升、亮屏首次请求延迟**，确认是否存在 `28 MiB` 过低导致 GC 抖动。
2. **A2. 后台磁盘 IO 与网络去重验证**：
   - 执行 3 次“飞行模式开/关”与 Wi-Fi ↔ 5G 切换，核对 `IO(写/跳过/增量读)` 与 `网络重置(原始/路由软重置/接口硬切换)`，验证批量追加与快照去重显著降低写盘次数。
3. **A3. UI 隐藏亮屏 vs 熄屏空闲功耗对比**：
   - 在相同轻负载浏览下对比 `BACKGROUND_ACTIVE` 与 `SCREEN_OFF_IDLE` 功耗曲线与系统 `BATTERY_USAGE` 事件，核对 `心跳=0`、`自动测速=0`、`主动探测=0`（空闲期）。

---

## 六、正式稳定性长测与四组同机对照（2h / 8h / 24h / 48h / 72h）

> 严格执行 [stability-acceptance.md](stability-acceptance.md)：所有正式长测必须 **拔掉 USB、脱离调试器**；未观测时段严禁宣称“零断流”。

### 1. 四组轮换对照（同设备、同网络、同授权节点/分流范围、同负载、同时长）

1. **`no_vpn_idle_baseline`**：未开启任何 VPN 的纯系统待机功耗基线；
2. **`clashbox_baseline`**：ClashBox（记录具体版本号与是否关闭违规保活开关）；
3. **`linkflow_normal`**：LinkFlow 正常模式；
4. **`linkflow_low_power`**：LinkFlow 低功耗模式（结合 A1 实测确认的最佳 `FreeOSMemory` 配置）。

### 2. 五档时长 × 两大场景（A. 完全空闲 / B. 持续实际使用）

- **15 分钟**：仅作基础烟测（降级）；
- **2 小时 / 8 小时（整夜锁屏）/ 24 小时（全天+过夜）/ 48 小时 / 72 小时**：
  - **完全空闲场景纪律**：锁屏期间 **严禁任何定时访问、人为心跳或持续 USB/调试器采集**；
  - **第二天解锁验收流程（关键红线）**：
    1. **不要提前打开 LinkFlow**；
    2. **不要提前点击通知栏重连**；
    3. 直接打开纳入隧道的第三方应用（如浏览器）发起真实**非缓存请求**；
    4. 记录 **首次请求是否成功与实际耗时**，同时排除直连回退与本地缓存造成的误判；
    5. 最后再打开 LinkFlow 核对 `TUN 双向计数`、`APP_KILLED(occurredAtMs vs receivedAtMs)`、`LastExit`、`openFdDelta`、`GC 次数` 与导出脱敏 JSON。

### 3. 脱敏归档核查

- 复制 [tests/stage2/device_evidence_template.json](../tests/stage2/device_evidence_template.json) 填入实测数据并另存为新报告（例如 `docs/stage2-device-test-report.md`）；
- 提交前确认 `git status` 绝不含 `signingConfigs`、`.p12`/`.cer`/`.p7b`、`libsingbox.so`、真实节点地址/凭据或原始 `hilog`。
