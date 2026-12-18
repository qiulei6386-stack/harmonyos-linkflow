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

---

## 七、首轮真机复测专项清单（Codex 本机编译 + 真机回归 `R1–R8`）

> 本节针对 `tests/stage2/2026-12-18/` 首轮实测暴露的 FD 飙升、过量重置、Dry-Run 45s 误停、停服快照残留、首次导入路由开关变灰与熄屏 20s 未降档问题，给出下一轮 Codex 本机编译与真机复测硬性步骤。**无需再手工打 `compatibility-60f65c6.patch`**（兼容改动已审核并正式合入 `develop` 主线）。

### 1. 本机零补丁直出编译（Codex / DevEco Studio 26.0.0）

1. 在本地工作副本拉取最新 `develop`，核对未引入任何脏文件：
   ```bash
   git fetch origin && git checkout develop && git pull --ff-only
   ```
2. 使用 `ohos-go v1.26.5-beta1` 重新编译 `libsingbox.so`（已包含 `ManagedTunFd`、`harmonyVPNFile` 致命退出上报、`FdBreakdown`、`ConnectionManager.CloseAll` 与单次重置修复）：
   ```bash
   export OHOS_NDK_HOME="<本地 DevEco SDK native 路径>"
   export OHOS_GO_BIN="<本地 ohos-go/bin/go 路径>"
   bash scripts/build_libsingbox_ohos.sh
   python3 scripts/verify_tlsdesc_elf.py app/entry/libs/arm64-v8a/libsingbox.so
   ```
3. 在 DevEco Studio 26.0.0 Release 配置仅存本地的调试签名 -> `Clean Project -> Build Hap(s)` -> `hdc install`。

### 2. 资源释放专项：不切网对照 + 连续三轮切网回归（P0）

保持本机测试仅允许系统浏览器（`com.huawei.hmos.browser`）白名单保护，严禁扩大接管范围：

- **对照 A（相同负载、不切网）**：连接真实节点 -> 浏览器访问非缓存页面 2 分钟 -> 分别记录 **切前 / 峰值 / 冷却 30 秒 / 冷却 3 分钟 / 停止后** 的 `openFdCount`、`fdBreakdown`（`socketTotal/tcp/udp/unix/netlink/pipe/epoll/anon/dev/file`）、`numGoroutine`、`activeConnections`、`processRssBytes`、`numGc`。
- **实验 B（连续三轮切网回归）**：同负载下连续执行 **3 轮** `Wi-Fi -> 蜂窝 -> 飞行模式(停留 15s 并在浏览器发起 1 次请求) -> 恢复 Wi-Fi`：
  - 每轮记录 **切网前 / 切换峰值 / 恢复后 30 秒 / 恢复后 3 分钟** 的 `openFdCount` 与完整 `fdBreakdown`；
  - 核对硬验收指标：
    1. `protectSuccess > 0`（证明 `auto_detect_interface: true` 已真正激活每套接字 `OH_NetConn_BindSocket`）；
    2. 飞行模式期间 `offlineDialAborts > 0`（证明离线快速中止无效拨号已生效）；
    3. `routerResetCount` 与 `interfaceResetCount` 接近 `networkSwitches`（消除单次切网 9 次路由重置）；
    4. 三轮冷却后 3 分钟的 FD 基线不随切网次数持续爬升；对仍保留的 FD 类别依据 `fdBreakdown` 说明其具体用途；
    5. 点击停止后，无残留 TUN 与系统路由，且沙箱内 `singbox_runtime_config.json` 已被自动删除。

### 3. 首轮 6 项具体 Bug 逐条真机核验（`R1–R6`）

| 复测项 | 操作步骤 | 验收通过标准 |
| --- | --- | --- |
| **R1. Dry-Run 45s 误停修复** | 开启 Dry-Run 启动核心 -> 退后台或锁屏超过 **60 秒** -> 返回 LinkFlow 前台 | 绝不触发 `ERR_CONNECT_WATCHDOG_TIMEOUT`，核心持续保持运行，不闪现旧 `tunFd` |
| **R2. 停止后快照一致性** | 真实节点运行后点击“停止并关闭路由” -> 立即检查 `ext_runtime_snapshot.json` 与 UI | UI 恢复 `IDLE / DISCONNECTED / tunFd=-1`，且 `ext_runtime_snapshot.json` 同步落盘为 `DESTROYED / IDLE / DISCONNECTED`（不再残留 `STOPPING/DISCONNECTING`） |
| **R3. 首次导入路由开关可用** | 清空凭据后，首次通过离线粘贴或单次 HTTPS 读取导入 REALITY 节点（**不切换第二个节点**） | 校验通过后 `仅浏览器路由 0.0.0.0/0` 开关**立即亮起可切换** |
| **R4. 两步同会话双向增量 E2E** | ① 未点“采样基线”直接点“核验” -> 应拒绝；② 点“1. 采样请求前基线” -> 不发新请求直接点“2. 核验” -> 应拒绝（防历史累计误判）；③ 浏览器发起真实非缓存请求 -> 点“2. 核验” | 仅当同会话新请求 `+tx > 0 && +rx > 0` 且确认命中预期出口时升格 `VERIFIED_EXPECTED_CHANNEL` |
| **R5. 熄屏 20s 空闲自动降档** | 真实节点浏览网页后**立即锁屏**，保持完全空闲 60 秒后观察日志/唤醒采样 | 锁屏瞬间进入 `SCREEN_OFF_ACTIVE_TRAFFIC (32 MiB)`，约 20.5 秒后即使保留空闲长连接也自动降档至 `SCREEN_OFF_IDLE (28 MiB / GOGC 25)`，解锁恢复 `40 MiB` |
| **R6. 凭据与运行配置清理** | 点击停止核心或“清空本地凭据”后检查应用沙箱 `stage1_probe/` | `singbox_runtime_config.json` 在停止与清空后均不存在；`local_profile_draft.json` 在清空后不存在 |

### 4. 拔线脱调试器四组长测归档（2h / 8h / 24h / 48h / 72h）

- 严格按第六节执行 **A. 无 VPN 基线 / B. ClashBox / C. LinkFlow 普通模式 / D. LinkFlow 低功耗模式** 四组同机同负载轮换对照，**全程拔掉 USB、脱离调试器**（严禁以连接 USB 80% 恒定电量推断省电效果）。
- 整夜 8h/24h 锁屏空闲后，**先用纳入白名单的系统浏览器直接发起非缓存请求并记录首次结果与耗时**，再打开 LinkFlow 导出脱敏报告。
- 复制新版 [tests/stage2/device_evidence_template.json](../tests/stage2/device_evidence_template.json)（`2.6.0-round3-p0-gate`）填入实测数据，按日期独立归档为新目录（例如 `tests/stage2/<YYYY-MM-DD>/`），严禁覆盖 `tests/stage2/2026-12-18/`、`tests/stage2/2026-12-18-round2/` 与阶段一历史归档。
- 提交前确认 `git status` 绝不含 `signingConfigs`、`.p12`/`.cer`/`.p7b`、`libsingbox.so`、真实节点地址/凭据、出口 IP 或原始 `hilog`。

---

## 八、第三轮 Codex 本机编译及真机复测操作手册（两大 P0 专项验收门禁）

> 本节针对第二轮真机复测（`tests/stage2/2026-12-18-round2/`，提交 `8df66b7`）确认的两项 P0 根因——**① `ohos-go 19667c7` 网卡/地址查询 FD 与原生内存泄漏**、**② `GradedRecoveryExecutor` 在多次独立正常切网后错误逐级升级至 L2/L3**——给出 Codex 可直接执行的第三轮构建、验证、验收与回退操作手册。**必须先通过本节两项 P0 门禁，再进入 2 小时 / 8 小时整夜 / 24–72 小时拔线保活与四组耗电对照。**

### 1. 干净构建流程（零全局修改、自动锁校验与隔离 Go Overlay）

1. 拉取最新 `develop` 分支并确认工作区干净（**严禁在 LinkFlow 根目录直接对 `ohos-go` 补丁执行 `git apply`**）：
   ```bash
   git fetch origin && git checkout develop && git pull --ff-only
   python3 scripts/verify_stage2.py
   node --test tests/stage1/stage1_logic.test.mjs
   node --test tests/stage2/stage2_core.test.mjs
   ```
2. 使用未改动的 `star4277/ohos-go` (`19667c7abfc332f848b5bd1f293e4aeb0e9991a9`, `v1.26.5-beta1`) 执行项目正式构建脚本：
   ```bash
   export OHOS_NDK_HOME="<本地 DevEco SDK native 路径>"
   export OHOS_GO_BIN="<本地 ohos-go 19667c7 bin/go 路径>"
   rm -rf core/linkflow-singbox/build app/entry/libs/arm64-v8a/libsingbox.so
   bash scripts/build_libsingbox_ohos.sh
   ```
   脚本会自动完成以下强校验（任一项失败即中止构建）：
   - 调用 `scripts/prepare_ohos_go_overlay.py` 核对 `third_party/sing-box-lock.json` 中补丁 SHA-256、上游提交 SHA、`go1.26.5` 版本以及 `src/net/interface_table_openharmony.go` 与 `src/net/cgo_unix_cgo.go` 的基准/补丁哈希；
   - 仅在 `core/linkflow-singbox/build/ohos_overlay/` 内生成隔离 Go `-overlay`（绝不修改用户全局 `GOROOT`、全局 SDK 或系统 Go），若检测到隔离副本已施加同版本补丁则自动跳过避免重复打补丁；
   - 通过 `-ldflags="-s -w -X linkflow.local/core/pkg/engine.ToolchainPatchID=ohos-go-19667c7-ifaddrs-fix-v1"` 注入补丁标识；
   - 通过 `python3 scripts/verify_tlsdesc_elf.py --require-ifaddrs-fix app/entry/libs/arm64-v8a/libsingbox.so` 核验 AArch64 `TLSDESC`（无 `TPREL64` / `DF_STATIC_TLS`）、10 个 `LF_*` 导出符号，**并强制核验动态符号表同时导入 `freeifaddrs`**，从二进制层面证明产物确由修复后的工具链编译。
3. 在 DevEco Studio 26.0.0 Release 中仅配置本地调试签名，执行 `Clean Project -> Build Hap(s)` 并安装至 HarmonyOS 7.0（API 26）真机。

### 2. 独立工具链 FD 对照复核（可选快速确认）

在正式 VPN 停止状态下，复用 `tests/stage2/2026-12-18-round2/fd-repro/` 对 **原始 `ohos-go 19667c7`** 与 **本仓锁定的 `0001-ohos-go-19667c7-fix-net-ifaddrs-fd-leak.patch` 隔离 overlay 版** 各运行一次独立离线诊断包，确认：
- 原始工具链 `control / interfaces / addrs / afterGC` 增量仍为 `0 / +6 / +6 / +12`；
- 修正版四项增量全部为 `0 / 0 / 0 / 0`。

### 3. 完整 VPN 客户端不切网基线 + 连续三轮以上切网回归（10 项必检记录）

保持仅接管系统浏览器（`com.huawei.hmos.browser`）白名单边界：

1. **核验运行时补丁印记**：启动真实节点后读取 `ext_runtime_snapshot.json`，确认 `coreMetrics.toolchainPatchId == "ohos-go-19667c7-ifaddrs-fix-v1"`。
2. **不切网基线（对照 A）**：在稳定 Wi-Fi 下以系统浏览器分 4 次请求非缓存随机页面（间隔总计约 2 分钟），分别记录 **开始 / 峰值 / 冷却 30s / 冷却 180s** 的：
   - 采集墙钟时间 `observedAtIso` **及** 快照实际生成时间 `snapshotUpdatedAtMs`（如快照老旧，记录滞后秒数并先发 `SYNC_METRICS` 或前台复核，严禁把旧快照当最新读数）；
   - `openFdCount`、`fdBreakdown`（`socketTotal/tcp/udp/unix/netlink/otherSockets/pipe/anonInodeEventpoll/anonInodeOther/devNode/regularFile`）、`activeConnections`、`numGoroutine`、`processRssBytes`、`numGc`、`interfaceRefreshCount`、`interfaceEnumCount`、`interfaceAddrQueryCount`、`interfaceRefreshSkipped`、`lastInterfaceCount`。
3. **连续三轮以上切网（实验 B）**：在同一外层 VPN 会话下（**不手动重连**）连续执行 **≥ 3 轮** `Wi-Fi -> 蜂窝 -> 飞行模式离线 (≥15s) -> 恢复 Wi-Fi`：
   - 每轮每阶段由白名单浏览器发起独立非缓存随机请求；
   - 每轮记录 **切换前 / 峰值 / 冷却 30 秒 / 冷却 180 秒** 的完整 FD、分类套接字、活动连接、协程、RSS、GC 与 `observedAtIso` / `snapshotUpdatedAtMs`；
   - 每轮读取 `ext_runtime_snapshot.json` 中的 `recoverySummary` 与事件日志，完整记录：
     - `l1Calls`、`l2Calls`、`l3Calls`、`l4Calls` 及对应 `lastTriggerReason`；
     - 核心重启次数（`coreMetrics.sessionId` 变化序列、`startCount`、`uptimeMs` 是否连续）；
     - TUN 重建次数（`tunFd` 是否保持不变）；
     - 每次复网后首次非缓存请求结果、是否命中预期通道、同窗口双向字节增量（**严禁跨核心重启或 TUN 重建相减累计字节**）及中断时长。
4. **收尾与保留项回归核验**：
   - 确认 VLESS REALITY 导入、首次导入即开浏览器路由、HarmonyOS TUN、逐套接字保护（`protectSuccess > 0, protectFailure == 0`）、离线拦拨（`offlineDialAborts > 0`）、Dry-Run 退后台 60s+ 不误停、熄屏事件驱动低功耗均无回归；
   - 点击停止后确认系统路由消失、扩展退出、`ext_runtime_snapshot.json` 为 `DESTROYED / IDLE / DISCONNECTED`、`tunFd == -1`、沙箱 `singbox_runtime_config.json` 与节点草稿均已清理。

### 4. 第三轮 P0 门禁通过标准（满足后方可进入 2h–72h 拔线长测）

1. **资源回收达标**：同负载下连续 3 轮以上切网后，冷却 180 秒的 `openFdCount` 与 `socketTotal` 不再呈现第二轮 `102 → 280 → 579 → 815` 的阶梯式净增；若仍有少量残留差值，依据 `fdBreakdown` 与 `interfaceRefreshCount` 明确归因。
2. **恢复升级达标**：连续 3 轮以上正常物理切网全程外层 `generation` 不变、核心 `sessionId` 不跳变、`uptimeMs` 连续递增，`recoverySummary.l2Calls == 0`、`recoverySummary.l3Calls == 0`，无需任何人工重连，每次复网后白名单浏览器首次非缓存请求均成功。
3. **停止回收达标**：停止后无残留隧道/路由/明文运行配置。

### 5. 独立回退命令（按两个 P0 提交分别可回退）

如需单独回退任一 P0 修复进行对照定位，可在本地临时分支执行（严禁强推 `develop` 或修改 `main`）：

```bash
# 仅回退 P0 #2（分级恢复与跨重启计数修复），保留 P0 #1 工具链 FD 修复
git revert --no-edit 74d532f

# 仅回退 P0 #1（ohos-go 工具链补丁集成与网卡查询计数），保留 P0 #2 恢复修复
git revert --no-edit 7e9ae0a
```

---

## 九、第四轮真机复测与拔线长测衔接操作手册（连接/协程回收、恢复时序与保活省电验收）

> 本节针对第三轮真机测试（`tests/stage2/2026-12-18-round3/`，归档提交 `0c74c49`，被测版本 `6b131e2`）确认的两项 P0 问题及 P1 低功耗优化——**① 切网后半关闭入站 TCP 流与上传协程残留导致 `activeConnections`（`4→7→10`）与 `numGoroutine`（`19→22→25`）阶梯增长**、**② 恢复执行器三类时序缺陷（异步 L3 重建期间误升 L4、旧/复放/离线确认清错新故障、待验证期反复切网消耗 L1→L4 预算）**、**③ 熄屏微弱保活报文阻挡 `SCREEN_OFF_IDLE` 与高频切屏 `FreeOSMemory` 抖动**——给出第四轮可直接执行的本机编译、短期门禁复测与拔线长测衔接手册。

### 1. 构建前主机端门禁与干净 ARM64 编译

1. 拉取最新 `develop` 分支，确认所有自动化门禁与原始第三轮复现脚本全绿（**严禁修改 `tests/stage2/2026-12-18-round3/` 内任何原始文件**）：
   ```bash
   git fetch origin && git checkout develop && git pull --ff-only
   python3 scripts/verify_stage2.py
   node tests/stage2/2026-12-18-round3/recovery-timing-repro.mjs --check
   node --test tests/stage1/stage1_logic.test.mjs
   node --test tests/stage2/stage2_core.test.mjs
   (cd core/linkflow-singbox && go vet ./... && go test -count=1 -v -race ./...)
   ```
   确认：
   - `recovery-timing-repro.mjs --check` 三条回归断言全部输出 `PASS` 且退出码为 `0`，同时 `unverified_fault_then_handoffs.tiers == [1]`、`delayed_confirmation_while_offline.accepted == false`；
   - Go 竞态检测包含固定负载对照、3 轮半关闭切网回归、12 轮连续切网压力测试与半关闭 linger 超时回收测试全部通过。
2. 沿用锁定的 `ohos-go 19667c7` 隔离 overlay 流程干净构建 `libsingbox.so` 并执行二进制校验：
   ```bash
   export OHOS_NDK_HOME="<本地 DevEco SDK native 路径>"
   export OHOS_GO_BIN="<本地 ohos-go 19667c7 bin/go 路径>"
   rm -rf core/linkflow-singbox/build app/entry/libs/arm64-v8a/libsingbox.so
   bash scripts/build_libsingbox_ohos.sh
   ```
   确认脚本自动通过 `prepare_ohos_go_overlay.py` 哈希锁校验、`ToolchainPatchID=ohos-go-19667c7-ifaddrs-fix-v1` 注入与 `verify_tlsdesc_elf.py --require-ifaddrs-fix` 校验。
3. 使用 DevEco Studio 26.0.0 Release（HarmonyOS 7.0 / API 26）本地签名编译 HAP 并安装至真机。

### 2. 短期门禁真机复测（全部通过后方可进入拔线长测）

全程保留仅接管系统浏览器（`com.huawei.hmos.browser`）白名单保护与默认路由默认关闭设置：

1. **固定负载不切网对照（Group A）**：
   - 在稳定 Wi-Fi 下以系统浏览器执行固定次数非缓存随机请求，记录 **基线 / 峰值 / 冷却 30s / 90s / 180s / 超过超时上限（≥310s）** 的 `observedAtIso`、`snapshotUpdatedAtMs`、`snapshotAgeSec`、`openFdCount`、`fdBreakdown`、`activeConnections`、`connectionLifecycle`（`stream`/`packet`/`flow` 的 `created`/`closed`/`active`/`maxLiveAgeMs`/关闭原因、`halfClosedActive`、`staleReclaimed`）、`numGoroutine`、`processRssBytes`、`numGc`。
2. **连续 3 轮切网回归 + ≥10 轮连续切网压力测试（Group B / C）**：
   - 在同一外层会话内（不手动重连），先完成 3 轮、再扩展至 **≥10 轮** `Wi-Fi -> 蜂窝 -> 飞行模式(≥15s) -> 恢复 Wi-Fi`，每轮发起非缓存随机请求；
   - 记录每轮飞行模式期间及复网后 **30s / 90s / 180s / 超过半关闭 linger（>65s）与 UDP NAT 超时上限（>310s）** 的 `openFdCount`、`socketTotal`、`activeConnections`、`connectionLifecycle`、`numGoroutine`、`processRssBytes`、`numGc` 与 `snapshotAgeSec`；
   - **硬验收标准**：
     - 飞行模式期间 `activeConnections` 回落至 `0`（消除第三轮 `0 → 3 → 6` 残留），`connectionLifecycle.stream.closedOffline` 与 `closedNetworkReset` 真实递增；
     - 3 轮及 10 轮切网冷却后 `openFdCount`、`socketTotal`、`activeConnections` 与 `numGoroutine` 不再呈阶梯式增长；对少量仍保留的活跃长连接，通过 `connectionLifecycle` 明确归属（stream/packet/flow）、上限及释放条件；
     - 全程 `coreMetrics.startCount == 1`、`coreSessionId` 不跳变、`uptimeMs` 连续、`recoverySummary.l2Calls == 0`、`recoverySummary.l3Calls == 0`，无需人工重连。
3. **锁屏省电降档、唤醒首请求与 UI 解耦核验**：
   - 正常浏览后锁屏保持空闲 60 秒以上：验证即使存在少量 TCP keepalive 报文（`<2 KiB`），扩展仍能自动进入 `SCREEN_OFF_IDLE (28 MiB / GOGC 25)` 且无周期性唤醒，快速开关屏时 `freeOsDebouncedCount` 生效抑制重复 `FreeOSMemory`；
   - 解锁后 **先不要打开 LinkFlow、不要点击重连**，直接通过纳入白名单的系统浏览器发起非缓存随机请求，记录首次请求是否成功、实际耗时、预期出口与同窗口双向流量增量，随后再核对 LinkFlow 快照；
   - 验证 LinkFlow 退后台或主界面销毁时，只要独立 VPN 扩展仍在运行，通知栏连接状态卡片继续保留且不中断数据面转发。
4. **保留项与干净停服回归**：
   - **Dry-Run 退后台 >65 秒**：确认不触发 45s watchdog 误停，返回前台仍正常运行；
   - **停止后清理**：确认系统路由消失、扩展退出、`ext_runtime_snapshot.json` 为 `DESTROYED / IDLE / DISCONNECTED`、`tunFd == -1`、`singbox_runtime_config.json` 与临时草稿均已清理。

### 3. 拔线长测与四组同条件功耗对照（短期门禁通过后执行）

短期门禁全部达标后，按 `docs/stability-acceptance.md` 逐步推进 **2 小时 -> 8 小时整夜锁屏 -> 24 小时日常 -> 48 小时 -> 72 小时**：

- **必须拔掉 USB 供电线、脱离调试器**（USB 供电期间电量恒定数据严禁用于证明续航改善）。
- **必须分开测试两类负载**：
  - **完全空闲场景**：锁屏期间严禁制造任何定时请求、应用层心跳或持续调试采集；次日解锁后先由白名单浏览器发起非缓存请求并如实记录首次成败与耗时（未观测时段严禁宣称零断流）。
  - **持续真实业务场景**：保持四组一致的浏览/视频/消息业务节奏。
- **四组同设备、同网络、同节点、同负载、同时长轮换对照**：
  1. `no_vpn_idle_baseline`（无 VPN 空闲基线）
  2. `clashbox_baseline`（ClashBox 对照组，记录是否关闭非合规保活选项）
  3. `linkflow_normal`（LinkFlow 正常模式）
  4. `linkflow_low_power`（LinkFlow 低功耗模式）
- 统一复制新版 [tests/stage2/device_evidence_template.json](../tests/stage2/device_evidence_template.json)（`2.7.0-round4-lifecycle-timing-gate`），归档至独立新目录 `tests/stage2/<YYYY-MM-DD>-round4/`（严禁覆盖 Round 1/2/3 与阶段一历史证据）。

### 4. 第四轮修复独立回退命令（按提交职责可逐项回退）

如需针对任一改动进行 A/B 对照定位，可在本地临时分支独立回退（严禁强推 `develop` 或修改 `main`）：

```bash
# 1. 仅回退 P1 保活与低功耗优化
git revert --no-edit ca06741

# 2. 仅回退 P0 #2 恢复机制时序修复
git revert --no-edit 4d1234a

# 3. 仅回退 P0 #1 连接资源及协程回收修复
git revert --no-edit 62c9725
```

---

## 第六轮真机复测验收清单（对应第五轮 P0/P1/P2 修复）

本清单用于 DevEco Studio 26.0.0 Release 在 HarmonyOS 7.0（API 26）真机编译、签名并复测第五轮归档（`a4cf5f5`）之后合入的 P0 / P1 / P2 修复。**严禁覆盖 `tests/stage2/2026-12-18-round5/` 历史档案与复现脚本原件**，新证据请单独归档至 `tests/stage2/<YYYY-MM-DD>-round6/`。

### 1. P0 断开后卡“断开中”修复验收
1. 连接真实授权节点并验证系统浏览器访问成功，随后在首页点击大圆按钮断开：
   - 验证无需重启应用，首页在系统撤销隧道后（正常立即撤销或 1–3 秒延迟撤销）自动恢复 `未连接 / DISCONNECTED`，通知栏卡片立即撤销。
   - 检查 `ui_vpn_control.json` 与 `ext_runtime_snapshot.json` 均已落盘收敛为 `IDLE / DISCONNECTED`、`tunFd == -1`、`stopConfirmedBySystem == true`，无残留 `STOPPING / TEARDOWN_STARTED / PENDING`。
2. 连续执行 3 次“断开 -> 立即再次连接 -> 断开”以及“点击断开 -> 切后台 5 秒 -> 切回前台”：
   - 验证旧断开复核回调不会误清新的连接会话；
   - 验证无需重启应用即可再次成功建立真实隧道。

### 2. P1 智能分流、应用例外、两层校验与 120 应用本地搜索验收
1. **一键智能分流（国内直连）**：在“分流”页点击一键启用智能分流并确认范围后，使用华为浏览器访问国内站点（如 `baidu.com` / `qq.com`）走直连，访问境外站点（如 `chatgpt.com` / `google.com`）走代理，且不要求手填任何包名。
2. **智能模式直接叠加应用例外与两层校验**：
   - 在“分流 -> 智能模式下的应用例外”点选常用图标或本地搜索 `QQ` / `微信` / `WA` / `ｑＱ` / `企微` / `QQ 音乐` / `B站` / `GPT`；
   - 核对未核验鸿蒙真实身份的原生候选（如未注入真实 `bundleName` 的 `QQ` / `微信`）诚实显示“身份未核验·未生效”，不猜测 Android 包名且不写入 `trustedApplications` / `blockedApplications`；
   - 核对 `WhatsApp` 指定走 VPN 时仅启用隔离规则 `whatsapp_core`，不波及 `facebook.com` / `instagram.com` / `meta.com`；
   - 若注入真实核验的国内应用身份并指定走 VPN，核对两层校验拦截 `blocked_cn_overlap_conflict` 并提示经确认的“仅所选 + 核心全部代理”可行模式；删除例外后该项恢复“跟随智能”且不影响其他例外。
3. **范围扩大重新确认**：扩大应用范围或更改为“全部代理”/移除绕过项时，必须弹出新的影响摘要并经明确确认后方可连接；点击“取消并保留原配置”后立即回滚；重启应用后未确认的范围仍拒绝静默连接。
4. **未收录应用隐私边界**：搜索 `未收录示例应用` 返回 0 命中，仅提供本机待核验备注（不生成任何流量规则）与仅含公开应用名的本机建议草稿预览，不上传设备清单或搜索词。

### 3. P2 保活省电、熄屏收敛与保留体验项验收
1. **熄屏空闲收敛与唤醒刷新（零后台轮询）**：
   - 浏览器加载完成后静置 >20 秒锁屏：核对 `COMMON_EVENT_SCREEN_OFF` 边缘直接落入 `SCREEN_OFF_IDLE`（日志显示 `edgeReset=true cooldownMs=0`），不再因锁屏前历史字节延迟至 20.5s / 80s；
   - 浏览器刚结束加载（<20 秒内）立即锁屏：核对仅安排一次 `8000ms` 预休眠边沿复核，静默后快速进入 `SCREEN_OFF_IDLE` 且无常驻定时器；
   - 锁屏静置数分钟后亮屏或返回前台：核对 `SCREEN_ON` / `ui_foreground_resume` 触发单次即时指标刷新，消除 240s 快照滞后，同时确认锁屏空闲期间保持零后台轮询。
2. **真机反馈专项体验与显示核对（离线无法替代真机渲染，须在 HarmonyOS 7.0 真机逐项确认）**：
   - **① 底部白带、系统手势与统一矢量图标**：
     - 在深色主题首页、配置、分流、设置四个界面检查底部系统手势横条（约占屏底 3%）：确认手势横条保留可见且未被隐藏或硬编码遮挡，底部导航栏可点击区位于手势条上方，同时导航栏卡片背景无缝覆盖至物理屏底边，**彻底消除全宽白带**；
     - 核对底部四个标签图标（首页 / 配置 / 分流 / 设置）均为本地打包 24×24 单色矢量 SVG，尺寸与基线完全对齐，选中态呈顶部指示条 + 主题蓝着色，**设置齿轮不再呈现彩色 emoji**；
     - 核对“分流”页无法读取系统应用图标的第三方应用均显示明确的本地中性分类占位图（无假冒官方商标），且全应用无缺失图片或破损占位。
   - **② 完整白色浅色主题（跟随系统 / 浅色 / 深色）**：
     - 在“设置 -> 界面外观主题”依次切换 `跟随系统`、`浅色`、`深色`，确认即时生效，杀掉并冷启动应用后保持所选偏好；
     - 在浅色模式下逐页检查全部六个界面（首页、连接配置、应用分流、日周流量统计、后台与省电、诊断日志）以及导入面板弹层、Canvas 流量曲线图（网格线/坐标轴/空态遮罩）、空态卡片、顶部状态栏图标反色、底部导航栏手势条反色及点击输入框弹出软键盘时的布局挤压与文字可读性；
     - 在 `跟随系统` 模式下切换鸿蒙系统深色/浅色模式，核对 `EntryAbility.onConfigurationUpdate` 实时同步窗口背景、状态栏、手势区与六个界面。
   - **③ 配置页单一输入框统一自动导入**：
     - 核对配置导入面板已取消“先选分类/协议/导入类型”的顶部标签流程，打开即呈现唯一输入框；
     - 分别主动粘贴：单条 VLESS REALITY、VLESS TLS、Trojan、Shadowsocks、`hysteria2://`/`hy2://`、含注释/重复/无效行/内嵌 Base64 的混合多行文本、明文订阅正文、Base64/Base64URL 订阅正文、`https://` 订阅地址及明文 `http://` 链接；
     - 确认不静默读剪贴板、粘贴 HTTPS 不自动访问、仅点击“读取订阅并预览”后单次拉取且拒绝 3xx 重定向、日志不记录凭据；预览区正确展示有效数/去重数/失败数及脱敏失败原因，点击取消或遇到错误时不损坏已保存配置；手动表单仅作为底部折叠的“高级回退：手动填写单个节点”。
   - **④ 首页与通知栏隧道连续时长核对**：
     - 保持长会话运行（如 >30 分钟），期间穿插切网（Wi-Fi ↔ 蜂窝）、锁屏、杀掉主 UI 进程后重新打开 LinkFlow；
     - 核对首页“隧道连续时长”及通知栏卡片时长锚定到运行中的 Go 核心连续会话（例如核心已连续运行 33 分钟时界面亦显示 `00:33:xx`，不再被 UI 冷启重挂或短暂物理切网错误重置为 `00:06:xx`）；
     - 核对用户主动断开或核心真正重启（`sessionId` 变更）后时长如实归零或按新核心会话重新计时；
     - 核对仅凭连续时长或 TUN 累计收发字节增长时，状态徽章仍保持诚实的“核心已就绪 · 待业务验证”，**绝不将传输统计误标为端到端“业务连通已验证”**。



---

## 第八轮真机验收方案（对应第七轮 P0 假连接 / P1 原生分流 / P2 保活与断电长测）

本方案用于 DevEco Studio 26.0.0 Release 在 HarmonyOS 7.0（API 26）ARM64 真机上对第七轮归档（`f9fa772`、`40a07d6`）之后合入的 P0 / P1 / P2 改动开展真机验收。**严禁覆盖 `tests/stage2/2026-12-18-round1..round7/` 历史实测档案及第五轮锁定文档**，本轮原始脱敏证据请独立归档至 `tests/stage2/<YYYY-MM-DD>-round8/`。

> **重要前置边界（USB 供电禁证续航）**：第七轮锁屏 320 秒观测期间手机连接 USB、电量读数恒定为 `80%`，**USB 供电数据严禁用来证明实际续航或省电改善**。所有能耗与续航结论必须来自下方第 4 节的**拔线、脱离调试器**同机对照长测。

### 1. P0 假连接与 UI 重建命令序号真机验收

1. **冷启动 / 覆盖安装 / 扩展异常退出核对**：
   - 在已连接状态下模拟扩展进程退出或保留数据覆盖安装新版 HAP 后冷启动 LinkFlow。
   - **通过条件**：
     - 首页在系统 VPN 核对完成前仅显示「正在核对连接」及蓝色雷达扫描态，**绝不瞬间闪出绿色「已连接」、运行计时、通知栏活动状态或分流已生效提示**；
     - 系统确认 `NO_VPN` 后，自动按会话代数清理旧连接记录、生效回执、通知栏与计时器，恢复「未连接」，不伪造 `destroy()`，不自动拉起；
     - 系统查询返回 `UNAVAILABLE` 或仅有其他应用 VPN（无本应用同代次活跃核心快照佐证）时，同样不得误报「已连接」。
2. **并发启停与活会话重接**：
   - 正常连接后杀掉主 UI 进程并立即重新打开 LinkFlow：
     - 验证活会话重接成功，首页、动效、连续时长、通知卡片与分流状态完全一致；
     - 立即触发刷新/切换设置，确认重建 UI 发出的第 1 条 `SYNC_METRICS` / `UPDATE_POWER_MODE` 即被扩展执行（不再因旧 `lastHandledCmdSeq` 忽略前几条命令）；
   - 在旧会话慢速 `NO_VPN` 核对尚未返回时迅速点击连接开启新会话：验证迟到的旧 `NO_VPN` 回调绝不会误停新会话。
3. **系统撤权与用户主动断开**：
   - 在系统 VPN 设置中撤销 LinkFlow 授权或主动点击断开，验证首页与通知一致收敛为未连接且不会自动重连。

### 2. P1 逐应用实际路径与共享 CDN 真机验收

1. **原生 App 本机检测与权限合规**：
   - 进入「分流」页搜索 `QQ`、`微信`、`WA`、`Facebook`、`X`、`ChatGPT`、`Google 相册`：
     - 验证无需输入任何包名，搜索结果清晰分区为「本机应用 / 网站 / 待核实」，共享容器（如华为浏览器、未核实浏览器）明确标注；
     - 对本机已安装的 QQ / 微信点击「检测本机是否安装」，验证普通三方应用权限下按需查询结果准确；未检出或查询受限时诚实显示「未知」，绝不判为未安装，不上传应用清单；
     - 确认默认应用范围保持保守（仅华为浏览器），开启或检测到原生身份后不静默扩大范围。
2. **保留浏览器 + 新增 App 跟随智能分流（及单隧道边界核验）**：
   - 为已识别的 QQ 选择「让 QQ 跟随智能分流（保留已有浏览器）」，核对影响预览明示「保留华为浏览器 + 新增 QQ + 单隧道内同一名单共用同一套智能规则」，点击取消后范围完整还原；再次确认并重连后，核对生效范围同时包含华为浏览器与 QQ。
   - 如选择「只让 QQ 全部用 VPN」，确认影响预览明确提示将替换原有范围且需确认，不会静默替换或接管整个共享容器。
   - **逐应用实际流量对照**：分别从华为浏览器、QQ、微信发起公开可辨识测试请求（不登录私密账号），核对浏览器与原生 App 各自真实出站路径，绝不以浏览器网页命中冒充原生 App 已走 VPN。
3. **指定节点 `A → B → A`、共享 CDN 与国内直连回归**：
   - 主节点设为 A，分别为 Facebook、X、WhatsApp 网站指定节点 B，验证三者走 B、百度/微信/QQ 网页仍走直连 D，取消指定后还原走 A 且配置中无残留 B 出站/DNS。
   - 分别配置 `Facebook=A + Messenger=B` 与 `Facebook=B + Messenger=A`，核对 `static.xx.fbcdn.net` 在分流预览、下发路由与 DNS 中保持 100% 一致并给出共享资源提示。

### 3. P2 切网恢复、普通文件 FD 分类归属与长连接观察

1. **连续 3 轮（及 10 轮压力）切网回归**：
   - 固定负载下连续执行 Wi-Fi → 蜂窝 → 飞行模式（≥25s，核对离线拨号中止）→ Wi-Fi 恢复；
   - 每轮在**切换前、恢复后 30s、90s、180s、330s 及 10 分钟**记录核心脱敏快照与快照年龄：
     - `openFdCount`、`socketTotal`、`regularFile` 以及新增的零路径普通文件子分类：`regularAppSandbox` / `regularSystem` / `regularProcSys` / `regularTmpMem` / `regularOther`（验证五项之和严格等于 `regularFile`，明确归因第七轮 `8 → 14` 的普通文件波动来源）；
     - `connectionLifecycle.stream` 中的 `active`、`maxLiveAgeMs`、`maxIdleAgeMs`、`idleOver5mActive`、`halfClosedActive`、`staleReclaimed` 及 `numGoroutine`、`processRssBytes`；
     - 核对冷却后总 FD 与套接字基线不再随切网轮次持续阶梯上升，健康全双工长连接不被无依据强杀，停止后隧道与路由完整清理（`tunFd == -1`）。
2. **熄屏低功耗与唤醒首请求**：
   - 验证 UI 切后台或熄屏后：首页大圆动画与 1.5s 前台刷新定时器立即停止，扩展无后台轮询、无空流量心跳；
   - 锁屏后进入 `SCREEN_OFF_IDLE` 静置，解锁后**先不打开 LinkFlow、不点击重连**，直接用纳入隧道的浏览器发起首个非缓存请求，记录成败与首请求耗时（对比第七轮 3.54s 基线），再打开 LinkFlow 核对唤醒及时刷新且核心启动次数仍为 1。

### 4. P2 拔线断电长测与四组能耗对照（核心续航验收）

1. **严格测试条件**：
   - **全程拔掉 USB 线、脱离调试器与充电器**，关闭自动亮度与无关大流量后台更新，四组使用同一部手机、同一蜂窝/Wi-Fi 信号环境、同一授权节点与相近起始电量（如 90%–95%）。
2. **四组轮换对照**：
   - **A 组**：无 VPN 空闲/日常基线；
   - **B 组**：ClashBox（记录版本与后台配置）；
   - **C 组**：LinkFlow 正常模式；
   - **D 组**：LinkFlow 低功耗模式。
3. **阶梯时长与双负载分离**：
   - **完全空闲场景**（2h → 8h 整夜锁屏 → 24h → 48h/72h）：锁屏期间严禁任何定时请求、应用层心跳或高频采集；次日解锁先由浏览器发首次非缓存请求并如实记录首次成败与耗时（未观测时段不宣称零断流）。
   - **持续日常业务场景**（2h → 8h → 24h）：保持四组一致的浏览、图文与消息节奏。
4. **必录脱敏对比指标**：
   - 每小时掉电百分点（`%/h`）、电池温升（起始/峰值/结束）、CPU 占用、RSS、GC 次数、`openFdCount` 及 `regular*` 分类变化、非预期断流次数、自动恢复成功率与耗时、最长中断时间、人工重连次数、唤醒首请求成功率与耗时。
