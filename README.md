# harmonyos-linkflow (LinkFlow)

**LinkFlow** 是面向 **HarmonyOS 7.0（API 26）** 的原生 ArkTS/ArkUI Stage 网络连接客户端，采用 **路线 A（`sing-box v1.14.9` + 内置 gVisor TUN，GPL-3.0-or-later）** 与已验证的 `ohos-go`（`19667c7`）FD 泄漏补丁 overlay。

应用已由阶段一/阶段二工程探针正式转向**可日常使用的第一版正式客户端**，保留深色石墨与科技蓝视觉体系、四标签导航（`首页` / `配置` / `分流` / `设置`）与六大真实功能界面，并将原有探针 / Dry-Run / FD 工程控制台隔离至仅 Debug 构建可见的 `pages/ProbeDebugPage`。

## 核心能力（v1.0.0-beta.1）

- **正式客户端主流程**：桌面名称 `LinkFlow`、正式深色石墨科技蓝图标与启动页、全中文界面、首次启动空态引导。
- **多方式配置导入与密钥库保护**：支持单条 VLESS REALITY / VLESS TLS / Trojan / Shadowsocks / Hysteria2 链接、已下载的离线明文或 Base64 订阅正文、以及用户主动触发的 HTTPS 订阅地址（拒绝 HTTP / 内嵌账号密码 / 静默跳转）导入；支持校验预览、去重、重命名、搜索、排序、手动更新与删除；**节点凭据与可选保存的订阅地址仅存入 HarmonyOS `@kit.AssetStoreKit` 平台安全存储，失败时严格 fail-closed，绝不退回明文存储，不自动读取剪贴板、不内置节点**。
- **六大原生界面**：首页（七态一键连接圆钮 + 真实连接时长 + 实时收发 + 低功耗开关）、连接配置、应用分流、日周流量统计（Canvas 双曲线趋势图 + 真实会话历史）、后台与省电、诊断日志（四类过滤 + 自动脱敏匿名导出）。
- **独立 VPN 扩展与保守分流安全边界**：核心运行在独立 `LinkFlowVpnExtensionAbility` 进程；初始默认保守范围为“仅所选应用 · 华为系统浏览器”；支持仅所选 / 绕过所选 / 全量模式，扩大作用范围需用户明确确认与授权，白名单无效或为空时拒绝连接（严禁静默转全局）；切节点前预校验并在失败时自动回滚；隔离的工程探针继续保持仅系统浏览器保护。
- **稳定性与低功耗保障**：内置第四轮边界修复（离线/切网/停核关闭归因精确统计、登记序号与清扫原子化防漏扫、异步 L3 重建超时后防过期回写 ACTIVE、L4 `-2005` 终止态禁在线重试、跨进程代次与物理网络代次绑定核验、锁屏持续传输停止后事件驱动降档至 `SCREEN_OFF_IDLE`）。

## 产品改进

[鸿蒙 VPN 客户端对比（12 个项目）](docs/competitive-analysis-2026-12-19.md) · [智能分流、保活、省电与常用功能开发清单](docs/client-improvement-plan.md)

## 仓库目录

| 目录 / 文件 | 用途 |
| --- | --- |
| [app/](app/) | HarmonyOS 7.0 (API 26) 原生 ArkTS/ArkUI Stage 客户端工程（`pages/Index.ets` 为正式入口，`pages/ProbeDebugPage.ets` 为隔离调试页） |
| [core/linkflow-singbox/](core/linkflow-singbox/) | Go 网络核心封装层、C-ABI 导出接口、`sing-box v1.14.9` 集成与连接生命周期回收 |
| [third_party/](third_party/) | 锁定版本清单（`sing-box-lock.json`）及 `ohos-go` 19667c7 FD 泄漏修复补丁 |
| [scripts/](scripts/) | ARM64 `libsingbox.so` 交叉构建脚本、`ohos-go` overlay 校验、ELF TLSDESC 检查与阶段静态验证脚本 |
| [design/](design/) | 深色石墨 + 科技蓝六界面设计稿与 UI Token 规范 |
| [docs/](docs/) | 需求基线、后台保活与省电研究、稳定性验收标准、第一版客户端构建与真机验证手册 |
| [tests/](tests/) | Node.js 单元测试、Go 竞态回归测试及第一/二/三轮脱敏真机归档证据 |

## 构建与本地测试

### 1. 自动化检查与单元测试（Linux / macOS / CI）

```bash
# 静态合规、权限、安全卫生、ArkTS 严格检查与历史证据保护
python3 scripts/verify_stage1.py
python3 scripts/verify_stage2.py

# Node.js 逻辑回归（阶段一、阶段二、Round 3/4 恢复时序、正式客户端数据与安全存储）
node --test tests/stage1/stage1_logic.test.mjs
node --test tests/stage2/stage2_core.test.mjs
node --test tests/stage2/client_v1.test.mjs
node tests/stage2/2026-12-18-round3/recovery-timing-repro.mjs --check

# Go 核心竞态回归（关闭归因、并发清扫、锁屏降档与资源回收）
cd core/linkflow-singbox && go vet ./... && go test -count=1 -race ./...
```

### 2. HarmonyOS ARM64 `libsingbox.so` 构建与 DevEco Studio 编译

详见 [docs/client-v1-build-and-verification.md](docs/client-v1-build-and-verification.md) 与 [docs/stage2-architecture-and-toolchain.md](docs/stage2-architecture-and-toolchain.md)：

1. 使用已锁定的 `ohos-go` 补丁 overlay 运行 `scripts/build_libsingbox_ohos.sh` 生成 `arm64-v8a/libsingbox.so` 并通过 `scripts/verify_tlsdesc_elf.py` 校验。
2. 在 **DevEco Studio 26.0.0 Release** 打开 `app/`，于本地配置签名（**严禁将签名配置、证书或密钥提交入库**；`app.json5` 保留 `bundleName: "com.linkflow.harmonyos.probe"` 以兼容现有本地调试签名）。
3. 构建并安装到 HarmonyOS 7.0（API 26）真机，按 [docs/client-v1-build-and-verification.md](docs/client-v1-build-and-verification.md) 完成真机验收。

## 分支与许可证

- **开发分支**：所有日常开发与提交均在 `develop` 完成，不修改 `main`，不强制推送。
- **开源许可证**：项目采用 [GPL-3.0-or-later](LICENSE)，第三方组件归属见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 提交前安全卫生检查

- 账号、密码、UUID、REALITY 公钥/Short ID、访问令牌、真实订阅链接、签名证书、私钥、设备标识及未脱敏原始日志均必须保存在仓库外。
- 提交前用 `git diff --cached` 复核暂存内容，确认 `app/build-profile.json5` 中 `signingConfigs` 为空且不含任何敏感字段。
