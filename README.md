# LinkFlow · HarmonyOS 原生网络连接客户端

LinkFlow 是面向 HarmonyOS 7.0（API 26）手机的原生 VPN 客户端，使用 ArkTS 和 ArkUI。新用户的兼容配置默认使用 LinkFlow 自主研发的 [MINI-BOX](core/mini-box/)，同时保留 sing-box v1.14.9。

**当前开发版为 `1.0.0-beta.2`（`1000101`），尚未公开发布。** 新包名 `com.qiulei.linkflow` 已登记。它可与原调试版 `com.linkflow.harmonyos.probe` 并排安装，不覆盖旧版，也不会自动继承节点、设置或 VPN 授权。桌面名称为 **LinkFlow**。需要保留旧配置时，使用与已安装应用包名和签名一致的本地升级包。仓库不提供节点或订阅。

[Beta 2 合并与验证记录](docs/beta2-integration-verification.md) · [隐私政策草稿](docs/privacy-policy-draft.md) · [两版并存与数据说明](docs/package-name-migration-plan.md) · [发布检查清单](docs/release-candidate-checklist.md)

## MINI-BOX 与内核选择

**新安装无需手动选核。** 在「设置 → 网络内核」选择「自动」时，LinkFlow 在启动前核对节点、分流规则、指定出口及备用节点。完整配置通过 MINI-BOX 校验就用它，否则使用通过检查的 sing-box 配置。升级保留原偏好。断开后可手动指定任一内核。手选 MINI-BOX 遇到不兼容的配置会提示原因。

[独立 Go 核心](core/mini-box/)的分流决策、DNS 缓存和出口选择逻辑由 LinkFlow 自主研发。该模块只依赖 Go 标准库和模块内代码。鸿蒙应用的 [TUN 转发](core/linkflow-singbox/pkg/minitun/)使用 gVisor，[协议适配](core/linkflow-singbox/pkg/engine/)复用 sing、sing-shadowsocks2、quic-go 等开源组件。参见[依赖与许可](THIRD_PARTY_NOTICES.md)。

**12 月 26 日验证** · [本轮报告](tests/stage2/2026-12-26-mini-default/README.md) · [完整源码补丁](tests/stage2/2026-12-26-mini-default/mini-box-default.patch) · [验证记录](tests/stage2/2026-12-26-mini-default/validation.json) · [上一轮三项修复](tests/stage2/2026-12-26-mini-tail/README.md)

| 范围 | 观察结果 |
| --- | --- |
| [早前构建 cf5ece5 真机](tests/stage2/2026-12-26-mini-tail/device/README.md) | 华为浏览器 3 个公开页面均有响应。恢复原配置后锁屏 12 分钟，13 次采样均见原 VPN 进程、隧道及同一会话回执。USB 供电，未测唤醒首请求及整夜续航。 |
| [四核离线分流](tests/stage2/2026-12-26-mini-default/reroute/README.md) | 4,860 项回放未见出口变化。MINI-BOX 在计分样本中直连 296/301 个国内目标，境外 472/472 个经节点。 |
| [开启 TLS 票据的 24 对模拟](tests/stage2/2026-12-26-mini-default/performance/README.md) | 40 并发整页 P50 配对耗时下降 5.91%，串行短连接 P95 增加 1.15%、P99 增加 6.09%。慢请求仍需优化。 |

自动选核与本轮补丁尚待真机验证。以下按各次测试时的版本记录。

**12 月 26 日 · MINI-BOX 并发下载与锁屏回归** · [完整报告](tests/stage2/2026-12-26-mini-downstream/README.md) · [源码补丁](tests/stage2/2026-12-26-mini-downstream/mini-box-downstream.patch) · [24 对短连接结果](tests/stage2/2026-12-26-mini-downstream/named-24.csv) · [锁屏对照](tests/stage2/2026-12-26-mini-downstream/idle-pair.csv) · [脱敏数据](tests/stage2/2026-12-26-mini-downstream/measurements.zip) · [验证记录](tests/stage2/2026-12-26-mini-downstream/validation.json)

**12 月 26 日 · MINI-BOX 上传与短连接** · [回归报告](tests/stage2/2026-12-26-mini-uplink/README.md) · [完整源码补丁](tests/stage2/2026-12-26-mini-uplink/mini-box-uplink.patch) · [12 轮对照](tests/stage2/2026-12-26-mini-uplink/comparison.csv) · [脱敏测试数据](tests/stage2/2026-12-26-mini-uplink/measurements.zip) · [验证摘要](tests/stage2/2026-12-26-mini-uplink/validation.json)

**12 月 26 日 · 四内核离线对照** · [分流、保活与性能报告](tests/stage2/2026-12-26-four-cores-tuning/README.md) · [完整源码补丁](tests/stage2/2026-12-26-four-cores-tuning/mini-box-source.patch) · [脱敏数据与验证记录](tests/stage2/2026-12-26-four-cores-tuning/verification.zip)

**12 月 26 日 · MINI-BOX 分流、保活与竞态复测** · [验证报告](tests/stage2/2026-12-26-mini-box-regression/README.md) · [汇总数据](tests/stage2/2026-12-26-mini-box-regression/summary.json) · [累计源码补丁](tests/stage2/2026-12-26-mini-box-regression/LinkFlow-618d469.patch)

101 个域名离线回放中，56 个国内样本有 50 个直连，15 个海外样本均走节点，另有 30 个其他样本。该次测试版本保留 sing-box 默认设置，MINI-BOX 供兼容配置手动试用。锁屏恢复和实际耗电仍待同机对照。

**12 月 25 日 · Beta 2 拔电过夜观察** · [真机报告](tests/stage2/2026-12-25-unplugged/README.md) · [脱敏数据](tests/stage2/2026-12-25-unplugged/battery.csv) · [完整源码和验证](tests/stage2/2026-12-25-unplugged/Validation.md)

整机在 7 小时 1 分钟内由 66% 降至 62%，早晨公开时间页面已更新。用户反馈约 16 小时后仍在运行。缺少整段隧道记录和关闭 VPN 的耗电对照。今天合并的 [MINI-BOX 转发](tests/stage2/2026-12-25-mini-box-forwarding/README.md)和[保活通知选项](tests/stage2/2026-12-25-keep-without-notice/README.md)仍待装机复测。

**12 月 25 日 · 四个内核离线实测** · [对比结果](tests/stage2/2026-12-25-four-cores/README.md) · [命令、统计与局限](tests/stage2/2026-12-25-four-cores/Validation.md)

MINI-BOX、sing-box、mihomo 和 Xray 在同一台 Linux 上做同样的事。MINI-BOX 锁屏时叫醒信号最少，网站走错的最少，连接多时内存最少；新建连接和大流量的 CPU 不是最省，单条连接上传最慢。[省电与智能分流的改动](tests/stage2/2026-12-25-mini-box-power-and-routing/README.md)要重新编译内核库，仍待装机复测。当时默认内核为 sing-box。

**12 月 23 日晚 · MINI-BOX 锁屏待机仍会断联** · [真机报告](tests/stage2/2026-12-23-evening-retention/README.md) · [系统退出时间线](tests/stage2/2026-12-23-evening-retention/incident.csv) · [脱敏采样](tests/stage2/2026-12-23-evening-retention/observations.csv) · [完整源码补丁](tests/stage2/2026-12-23-evening-retention/LinkFlow-527a9c4-evening.patch) · [验证记录](tests/stage2/2026-12-23-evening-retention/Validation.md)

系统在 19:30:37 因低内存回收了后台 VPN 扩展。解锁后隧道没有自行恢复。打开应用后，首页显示未连接和正确原因，手动重连及浏览器新请求通过。此次接入 USB，无法推算拔电耗电。当时默认内核为 sing-box。

**12 月 23 日 · 午间 VPN 进程回收** · [现场排查](tests/stage2/2026-12-23-midday-retention/README.md) · [三次回收时间线](tests/stage2/2026-12-23-midday-retention/events.csv) · [脱敏观测](tests/stage2/2026-12-23-midday-retention/observations.csv) · [复现测试](tests/stage2/2026-12-23-midday-retention/midday.test.mjs) · [完整修复补丁](tests/stage2/2026-12-23-midday-retention/linkflow-midday.patch) · [合并验证](tests/stage2/2026-12-23-midday-retention/Validation.md)

旧版在当天 11:49 再次因低内存被系统回收，打开应用后才收到延迟通知。本次合并包含扩展资源释放、两套内核的休眠与连接恢复、节点地址校验及 DNS 回退。新版仍需同机锁屏对照，尚未确认能防止系统回收。

**12 月 23 日 · 锁屏断联排查** · [故障报告](tests/stage2/2026-12-23-overnight-retention/README.md) · [两次回收记录](tests/stage2/2026-12-23-overnight-retention/events.csv) · [完整源码补丁](tests/stage2/2026-12-23-overnight-retention/linkflow-retention.patch) · [验证记录](tests/stage2/2026-12-23-overnight-retention/Validation.md) · [测试统计](tests/stage2/2026-12-23-overnight-retention/results.csv)

22 日晚升级后，系统因低内存两次回收 VPN 进程。第二次回收到下次成功建隧间隔 7 小时 9 分 50 秒。23 日的修复已通过离线回归和编译，整夜锁屏、唤醒首请求和拔电耗电仍待真机验证。

**12 月 22 日晚 · 三应用分流与后台退出** · [故障排查报告](tests/stage2/2026-12-22-phone-recovery/README.md) · [回收时间线](tests/stage2/2026-12-22-phone-recovery/exits.csv) · [三应用采样](tests/stage2/2026-12-22-phone-recovery/trio.csv) · [完整源码补丁](tests/stage2/2026-12-22-phone-recovery/linkflow-recovery.patch) · [验证记录](tests/stage2/2026-12-22-phone-recovery/Validation.md)

旧版有 4 条后台低内存回收记录。修复版已原地安装，1,263 项应用测试及 20 轮共 140 项 AnyTLS 竞态回归通过。新版的唤醒联网、宿主内应用和拔电耗电仍待实测。

**12 月 22 日双内核合并复核** · [三项修复、复现源码与验证报告](tests/stage2/2026-12-22-mini-box-review/README.md) · [脱敏统计](tests/stage2/2026-12-22-mini-box-review/results.csv)

当时应用层 1,249 项通过，额外开启的 AnyTLS 竞态检测出现一次失败。后续修复与验证见上方晚间报告。mini-box 锁屏退出原因和实际耗电待真机复核。

12 月 21 日离线验证 · [锁屏与切网优化](tests/stage2/2026-12-21-reliability/README.md) · [智能分流、自动恢复与省电回归报告及完整补丁](tests/stage2/2026-12-21-smart-routing-power/README.md)。

[会话恢复回归 · 901 项通过](tests/stage2/2026-12-21-session-recovery-power/README.md) · [源码补丁](tests/stage2/2026-12-21-session-recovery-power/LinkFlow-20261221-1033.patch) · [复现与对照数据](tests/stage2/2026-12-21-session-recovery-power/data)。本轮实际续航和夜间保活仍待真机对照。

**mini-box 双内核开发版** · [离线验证报告 · 1,144 项应用测试通过](tests/stage2/2026-12-21-mini-box-routing/README.md) · [累计源码补丁](tests/stage2/2026-12-21-mini-box-routing/LinkFlow-mini-box-full.patch) · [复现源码](tests/stage2/2026-12-21-mini-box-routing/replay) · [对照数据](tests/stage2/2026-12-21-mini-box-routing/evidence)

12 月 21 日版本默认使用 sing-box，兼容的配置可手动选择 mini-box。本轮修复共享 IP 时的节点选择及切网后的旧缓存问题。模拟待机结果不能代替真机耗电对照。

**12 月 21 日双内核真机对照** · [实测报告](tests/stage2/2026-12-21-dual-core/Report.md) · [367 条脱敏记录、完整补丁与复算方法](tests/stage2/2026-12-21-dual-core/README.md) · [后续离线验证](tests/stage2/2026-12-21-dual-core/Followup.md)

仅接管华为浏览器，两个内核各 6 次 Wi-Fi 恢复均成功。候选 mini-box 锁屏后扩展和隧道消失，保活未通过。当晚缺少同条件的 sing-box 锁屏样本。

**12 月 22 日双内核锁屏复测** · [真机报告](tests/stage2/2026-12-22-dual-core/Report.md) · [95 条脱敏记录及完整源码补丁](tests/stage2/2026-12-22-dual-core/README.md) · [验证记录](tests/stage2/2026-12-22-dual-core/Validation.md)

本次 sing-box 锁屏 300 秒，唤醒后首个请求成功。mini-box 到第 248 秒仍有原进程和隧道，未复现前一晚的退出。mini-box 唤醒联网、长时保活和拔电耗电仍待验证。当时默认内核为 sing-box。

**12 月 22 日 mini-box 离线优化** · [四项改动和完整补丁](tests/stage2/2026-12-22-mini-box/README.md) · [验证报告](tests/stage2/2026-12-22-mini-box/Validation.md) · [复现源码](tests/stage2/2026-12-22-mini-box/replay/README.md)

修复共享地址出口过期、共享统计漏记和 DNS 重置后的连接残留，降低连续临时读错时的重试频率。276 项主机竞态测试通过。这些变更晚于上面的真机复测，锁屏恢复与实际耗电仍待验证。

## 主要功能

- **智能分流**　打开后，出境易、卓易通和华为浏览器按网站规则选择直连或经节点转发。宿主内其他应用的后台请求也可能纳入处理。可在高级设置中调整应用范围、网站规则和指定节点。
- **导入配置**　支持扫码、粘贴、文件和 HTTPS 订阅。可导入 VLESS REALITY、VLESS TLS、Trojan、Shadowsocks、Hysteria2 等配置。Clash 策略组的支持范围和限制见[功能进度](docs/daily-features-progress.md)。
- **选择节点与恢复**　可主动测速、按组优选、设置备用节点。IPv6 双栈默认关闭。更改后请在下次连接时核对生效范围。
- **状态与省电**　首页显示连接、流量和验证状态，设置中可调整低功耗模式、网络切换恢复及通知。保留连接检查和脱敏诊断，移除工程调试页。
- **本机数据**　保存的凭据由 HarmonyOS Asset 保护。连接时私有目录会暂存运行配置，正常读取后清理。订阅地址默认不保存，自动检查需手动开启。

## 产品改进

[鸿蒙 VPN 客户端对比（12 个项目）](docs/competitive-analysis-2026-12-19.md) · [智能分流、保活、省电与常用功能开发清单](docs/client-improvement-plan.md)

## 仓库目录

| 目录 / 文件 | 用途 |
| --- | --- |
| [app/](app/) | HarmonyOS 7.0 (API 26) 原生 ArkTS/ArkUI Stage 客户端工程（`pages/Index.ets` 为正式入口） |
| [core/mini-box/](core/mini-box/) | 自研 Go 核心、智能分流、DNS、出口策略与平台接口 |
| [core/linkflow-singbox/](core/linkflow-singbox/) | Go 网络核心封装层、C-ABI 导出接口、`sing-box v1.14.9` 集成与连接生命周期回收 |
| [third_party/](third_party/) | 锁定版本清单（`sing-box-lock.json`）及 `ohos-go` 19667c7 FD 泄漏修复补丁 |
| [scripts/](scripts/) | ARM64 `libsingbox.so` 交叉构建脚本、`ohos-go` overlay 校验、ELF TLSDESC 检查与阶段静态验证脚本 |
| [design/](design/) | 深色石墨 + 科技蓝六界面设计稿与 UI Token 规范 |
| [docs/](docs/) | 需求基线、后台保活与省电研究、稳定性验收标准、客户端构建与真机验证手册 |
| [tests/](tests/) | Node.js 单元测试、Go 竞态回归测试及历轮脱敏真机验证记录 |

## 构建与本地测试

### 1. 自动化检查与单元测试（Linux / macOS / CI）

```bash
# 静态合规、权限、安全卫生、ArkTS 严格检查与历史证据保护
python3 scripts/verify_stage1.py
python3 scripts/verify_stage2.py

# Node.js 回归套件与第三轮恢复时序复现
node --test tests/stage1/*.test.mjs tests/stage2/*.test.mjs
node tests/stage2/2026-12-18-round3/recovery-timing-repro.mjs --check

# Go 核心竞态回归（关闭归因、并发清扫、锁屏降档与资源回收）
(cd core/linkflow-singbox && go vet ./... && go test -count=1 -race ./...)
```

### 2. HarmonyOS ARM64 `libsingbox.so` 构建与 DevEco Studio 编译

参考[构建与真机验证手册](docs/client-v1-build-and-verification.md)、[工具链说明](docs/stage2-architecture-and-toolchain.md)和[无签名构建与回退手册](docs/unsigned-hap-build-and-upgrade.md)。

1. 按锁定版本运行 `scripts/build_libsingbox_ohos.sh`，生成 ARM64 `libsingbox.so` 并通过 ELF 校验。
2. 在 DevEco Studio 26.0.0 Release 打开 `app/`。真机调试时，使用与 `com.qiulei.linkflow` 和目标设备匹配的本机签名配置。
3. 在应用详情中确认版本为 `1.0.0-beta.2`，按手册验证。历史真机数据仅供回归对照，不能代替当前版本测量。

## 分支与许可证

- 日常开发在 `develop` 进行。`main` 提供项目介绍。
- 项目采用 [GPL-3.0-or-later](LICENSE)，第三方组件归属见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 提交前安全卫生检查

- 账号、密码、UUID、REALITY 公钥/Short ID、访问令牌、真实订阅链接、签名证书、私钥、设备标识及未脱敏原始日志均必须保存在仓库外。
- 提交前用 `git diff --cached` 复核暂存内容，确认 `app/build-profile.json5` 中 `signingConfigs` 为空且不含任何敏感字段。
