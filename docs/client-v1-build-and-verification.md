# LinkFlow 构建与真机验证手册

本文适用于 HarmonyOS 7.0（API 26）手机与 DevEco Studio 26.0.0 Release。当前版本尚未公开发布，已完成的检查见[合并与验证记录](beta2-integration-verification.md)。

> **安装前核对**　桌面名称均为 **LinkFlow**，请核对包名和签名。新包名为 `com.qiulei.linkflow`，版本为 `1.0.0-beta.2`（`1000101`）。请保留原调试版 `com.linkflow.harmonyos.probe`。新应用不自动继承旧数据和 VPN 授权。签名材料、节点凭据、订阅和原始日志留在本机仓库外。

## 1. 客户端入口与诊断

`EntryAbility.ets` 加载 `pages/Index.ets`。一级标签为首页、配置、分流和设置。Debug 与 Release 使用同一套页面，不注册工程调试页。

| 页面 | 主要核查内容 |
| --- | --- |
| `HomeTabView.ets` | 首次引导、连接与验证状态、时长、当前节点、作用范围、流量与低功耗开关 |
| `ProfilesTabView.ets` | 扫码、粘贴、文件、订阅与预览，节点管理、批量测速和策略组 |
| `SplitTunnelTabView.ets` | 智能分流开关，高级设置中的应用范围、指定节点和规则包 |
| `TrafficStatsView.ets` | 日周趋势、日期切换和会话历史 |
| `SettingsTabView.ets` | 后台、电源、重连、备用节点、IPv6、隐私说明和数据清除 |
| `DiagnosticsLogView.ets` | 连接、切网与电源记录，脱敏预览和导出 |

## 2. 本机编译与安装步骤

### 2.1 重新编译 ARM64 `libsingbox.so`（含第四轮 Go 核心修复与 `ohos-go` 19667c7 补丁）

```bash
export OHOS_GO_BIN=/path/to/star4277-ohos-go-19667c7/bin/go
export OHOS_NDK_HOME=/path/to/HarmonyOS/Sdk/26/native
bash scripts/build_libsingbox_ohos.sh
python3 scripts/verify_tlsdesc_elf.py --require-ifaddrs-fix app/entry/libs/arm64-v8a/libsingbox.so
```

构建后检查以下三项。

- `prepare_ohos_go_overlay.py` 校验 `ohos-go` 上游 commit `19667c7abfc332f848b5bd1f293e4aeb0e9991a9` 及补丁 SHA-256 通过。
- `verify_tlsdesc_elf.py` 确认产物为 AArch64 ELF 且无不兼容 TLSDESC 重定位。
- 产物已就位至 `app/entry/libs/arm64-v8a/libsingbox.so`（切勿将该二进制提交入库）。

### 2.2 在 DevEco Studio 26.0.0 Release 中构建并签名

1. 打开 `app/` 工程，确认 `compileSdkVersion` / `compatibleSdkVersion` / `targetSdkVersion` 为 `26.0.0`。
2. 在 DevEco Studio 本地 `Project Structure -> Signing Configs` 为新包名配置本机调试签名（切勿把修改后的 `build-profile.json5` 提交至 Git）。
   - 模块清单声明了受限权限 `ohos.permission.KEEP_BACKGROUND_RUNNING_SYSTEM`。以前生成的调试签名里没有它，装不上，要先重新生成调试签名。
   - 不想重新生成时，只删掉清单里的这一项权限，其余不动。LinkFlow 会改用数据传输。
3. 执行 `Clean Project` -> `Build Hap(s)`，按[安装目标](package-name-migration-plan.md)核对 HAP 的包名和签名。保留数据时仅使用同包名同签名的升级包，不卸载原调试版。

## 3. 真机验收清单

以下项目用于记录新包的实际表现。只有确认网络测试范围后才启动 VPN，避免打断其他应用的连接。

### A. 桌面呈现与冷启动恢复

- [ ] 原地升级后确认只有一个 **LinkFlow** 图标、版本为 `1.0.0-beta.2`、原节点和设置仍在。独立安装新包时确认首次启动显示空态，不自动读取剪贴板。
- [ ] 用授权配置验证扫码、单条链接、文件、离线明文或 Base64 正文、HTTPS 订阅的预览、去重、命名、搜索、排序、更新与删除。
- [ ] 冷启动后核对本版本已保存的配置、分流与省电偏好。以合成数据检查 `linkflow_profiles_v1.json` 不含真实地址、凭据和订阅网址。
- [ ] 核实备份仅迁移偏好和分流设置。针对缺失节点，用户应能预览并决定如何处理。

### B. 联网、分流与节点切换

- [ ] 核对首次连接的应用范围。用华为浏览器访问新页面，观察流量增长和连接时长。取消 VPN 授权后，应出现明确提示且不显示已连接。
- [ ] 开启智能分流，核对出境易、卓易通和华为浏览器同时进入作用范围。分别核对新请求的进隧道和出口证据，并确认范围外的应用直连。
- [ ] 在高级设置中核对空白名单拒绝连接、扩大范围明确确认、指定节点、规则更新预览与断开后应用。检查启用 IPv6 前后的实际覆盖范围。
- [ ] 验证切换至不可用节点后可回滚，撤销授权或手动断开后不会自动拉起。核对组内优选与独立主路由策略，定时测速仅在明确开启后运行。

### C. 独立扩展同步、通知操作与后台设置

- [ ] 保持连接时从最近任务划掉 LinkFlow 后重新打开。首页自动对齐运行中的扩展状态与真实流量/时长，不重启隧道。
- [ ] 从通知栏点击“断开”后界面与扩展均恢复 `DISCONNECTED`。停止、撤权或进入 L4 终止故障后，网络切换或重开界面均**不会**自动拉起隧道。
- [ ] 在“设置”页关闭“允许后台运行”后退至后台，验证连接安全断开。重新开启后退后台可维持独立 VPN 扩展转发。
- [ ] 切换“低功耗模式”与“自动重连”，确认运行状态与诊断日志有真实记录。
- [ ] 系统因内存不足结束后台 VPN 后，解锁或打开 LinkFlow。“自动重连”开启时，应自动连回，首页写明结束的时间。刚连回时马上点首页按钮，不得把它断开。关闭时只提示，点一次恢复。主动断开、在系统设置里断开、换成别的 VPN 之后，都不得自动连回。
- [ ] 连接 VPN 后查看“设置”里的「后台保活」，应写明已生效、任务类型和每 30 分钟约 15 KB 的流量，通知栏应多一条后台任务通知。锁屏 5 分钟后，用 hdc 读 VPN 进程的 `oom_score_adj`，应在 300 左右。关闭开关或断开连接后，通知应消失。划掉这条通知后，设置里应写明已被移除，不得马上重新申请，流量次数应继续增加。打开「不显示系统通知」后，通知应马上消失，VPN 不断开，锁屏或重新打开 LinkFlow 后都不得再出现。
- [ ] 打开网页的途中关掉 Wi-Fi，换到移动数据，页面应接着出来，不用手动刷新。反过来再试一次，两个内核都做。
- [ ] 连着 VPN 锁屏几分钟。通知应写“LinkFlow 上次状态”和更新时间，不写网速和流量。桌面卡片应写“… 更新”，不写时长。解锁进入 LinkFlow 后恢复正常。
- [ ] 主节点用 Hysteria2 或 TUIC，并设好备用节点。开着一个会收消息的应用锁屏，让主节点停止工作，应自动换到备用节点，消息继续到达。
- [ ] 按“设置”里「多任务加锁」的说明，在多任务界面把 LinkFlow 的卡片往下拉，应出现小锁。连接 VPN 后点一键清理，LinkFlow 和 VPN 都应继续运行。
- [ ] 从设置和诊断页检查脱敏预览及导出。分享前检查导出的完整文件，确认无敏感字段。

### D. 第四轮边界修复真机复测

- [ ] 切换网络后核实连接恢复。运行连接生命周期离线测试，检查离线、切网和停核对应的关闭原因。
- [ ] 锁屏期间先发起持续下载/音频流（进入 `SCREEN_OFF_ACTIVE_TRAFFIC` / `screen_off_active`），传输结束后静置观察，确认自动事件驱动降档至 `SCREEN_OFF_IDLE` / `screen_off`（28 MiB / GOGC 25）且无高频唤醒。
