# 阶段一遗留问题修复与验证记录

> 说明：本记录仅追加归档阶段一遗留问题修复与自动化验证结果，**保留并完全不覆盖**此前 HarmonyOS 7.0.0.115 真机实测原始记录 [stage1-device-test-report.md](stage1-device-test-report.md) 与 [device_evidence.json](../tests/stage1/device_evidence.json)。

---

## 一、修复清单与根因分析

### 问题一：VPN 停止后状态滞留 `STOPPING / DISCONNECTING` 及跨进程并发写丢失

1. **根因确认**：
   - **扩展进程退出前异步清理未完成**：在 HarmonyOS Stage 模型中，`VpnExtensionAbility.onDestroy()` 是同步生命周期回调。原 [LinkFlowVpnExtensionAbility.ets](../app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets) 在 `onDestroy()` 内直接调用异步 `teardownProbeTunnel()` 并先执行 `await this.vpnConnection.destroy()`，在建隧成功后的轮次中，系统于 `onDestroy()` 返回后即回收扩展进程，导致 `await` 之后的清理日志与 `IDLE` 快照从未落盘。
   - **共享单文件并发覆盖**：UI 进程（[SystemProbeService.ets](../app/entry/src/main/ets/services/SystemProbeService.ets)）与 VPN 扩展进程此前共同读写同一份 `vpn_snapshot.json` 与 `probe_events.jsonl` 且共用 `${targetPath}.tmp` 临时文件名，实测在 `08:37:10.625` 出现共享事件文件丢失 UI 回调记录；同时 `stopVpnProbe()` 在调用 `stopVpnExtensionAbility()` 后直接原样返回旧快照。
2. **工程修复**：
   - **单写入者跨进程隔离**（[ProbeBridge.ets](../app/entry/src/main/ets/common/ProbeBridge.ets)）：
     - 拆分为 `ui_control_state.json`（UI 独占写）、`ext_runtime_snapshot.json`（扩展进程独占写）、`ui_events.jsonl` / `ext_events.jsonl` / `sys_events.jsonl`（按来源分流写入），并使用 `${targetPath}.${writerTag}.${timestamp}.${seq}.tmp` 唯一临时文件路径。
     - `loadEvents()` 通过 [VpnStateReconciler.ets](../app/entry/src/main/ets/common/VpnStateReconciler.ets) 无损合并排序去重，彻底消除跨进程读写覆盖。
   - **同步落盘与竞态防护**（[LinkFlowVpnExtensionAbility.ets](../app/entry/src/main/ets/vpn/LinkFlowVpnExtensionAbility.ets)）：
     - `onDestroy()` 在任何 `await` 之前**同步**写入 `TEARDOWN_STARTED` / `extensionAlive=false` / `tunFd=-1` / `previousTunFd`；若建隧期间收到停止信号（`this.destroying === true`），在 `create()` 返回后立即销毁句柄防止泄漏。
   - **代数围栏与权威系统核验（禁止固定延时伪造）**（[VpnStateReconciler.ets](../app/entry/src/main/ets/common/VpnStateReconciler.ets)、[SystemProbeService.ets](../app/entry/src/main/ets/services/SystemProbeService.ets)）：
     - 引入单调递增 `generation` 编号；旧代数回调或扩展快照绝对无法覆盖新一次启停请求。
     - `stopVpnProbe()` 在 `stopVpnExtensionAbility()` resolve 后调用 `connection.getAllNets()` + `getNetCapabilities()` 真实检查系统中是否仍存在 `NetBearType.BEARER_VPN`；仅当 `stopVpnExtensionAbility` 确认且系统无活跃 VPN（或扩展明确完成 `destroy()`）时恢复 `IDLE / DISCONNECTED`、`tunFd = -1`；若 `stop` 或 `destroy()` 返回真实错误码则保留 `ERROR / FAILED` 与完整错误码。

### 问题二：应用可见性探针 `canOpenLink("mailto:test@example.com")` 返回 `17700055`

1. **根因确认**：
   - 依据 HarmonyOS `bundleManager.canOpenLink(link)` API 规范，参数需采用包含 `://` 的层级式 Scheme 语法（如 `https://example.com`、`mailto://`），否则抛出 `17700055`（`The specified link is invalid`）。原探针未对返回/错误码分级，造成格式错误与“目标应用未安装”混淆。
2. **工程修复**：
   - 新增纯 ArkTS 分类器 [AppVisibilityClassifier.ets](../app/entry/src/main/ets/common/AppVisibilityClassifier.ets) 与结果枚举 `AppVisibilityOutcome`：
     - `OPENABLE`（`true`）
     - `NOT_OPENABLE`（`false`，格式与 `querySchemes` 均合法但设备无匹配处理器）
     - `INVALID_LINK_FORMAT`（`17700055`，明确标注链接格式异常，禁止误判为应用未安装）
     - `INVALID_PARAMETER`（`401`）
     - `SCHEME_NOT_DECLARED`（`17700056`）
     - `PERMISSION_RESTRICTED`（`201` 与全量包列表特权权限边界说明）
   - `runAppVisibilityProbe()` 保留 `getBundleInfoForSelf`、`https://example.com`，并将邮件测试拆分为 `mailto://`（规范 URI 格式）与 `mailto:test@example.com`（`17700055` 诊断验证），未申请任何系统特权权限。

### 编译兼容性与构建规范修正

- [Index.ets](../app/entry/src/main/ets/pages/Index.ets)：将第 189 行（原 176 行）`FontWeight.SemiBold` 正式修正为 `.fontWeight(600)`；[verify_stage1.py](../scripts/verify_stage1.py) 新增静态拦截规则防止回退。
- [entry/oh-package.json5](../app/entry/oh-package.json5)：将模块版本号由 `0.1.0-stage1` 规范化为 `0.1.0`，消除 Hvigor 发布版本格式告警。
- [stage1-device-test-runbook.md](stage1-device-test-runbook.md)：修正 `hdc shell hilog` 过滤域（`-D 0xD001`，覆盖 `LinkFlowProbeSvc`/`LinkFlowVpnExt`/`LinkFlowEntry`/`LinkFlowProbe`）并同步更新测试 2、4 验证步骤。

---

## 二、验证状态边界

| 检查项 | 执行环境 | 结果 | 说明 |
| --- | --- | --- | --- |
| 静态配置/资源/权限/安全/ArkTS 规则 | 本机 Linux (`verify_stage1.py`) | **通过** | 验证 JSON5、资源引用、特权权限禁用、`signingConfigs: []`、`FontWeight.SemiBold` 禁令 |
| 脱敏、分流规则、状态和解与可见性分类单测 | 本机 Node 22 (`stage1_logic.test.mjs`) | **通过** | 含 `TEARDOWN_STARTED` + `NO_VPN` 恢复 `IDLE`、`VPN_STILL_ACTIVE` 拒绝伪装空闲、`generation` 围栏、事件合并、`17700055` 分类 |
| DevEco Studio 26.0.0 全量 HAP 编译 | 本地工作站（待真机轮次确认） | **待验证** | 当前云端 VM 无 HarmonyOS SDK，须在本地 DevEco Studio 编译复测 |
| HarmonyOS 7.0.0.115 真机停止恢复与 `mailto://` 复测 | 真机（待下一轮实测） | **待验证** | 纳入阶段二统一真机手册中第一部分回归核验 |
