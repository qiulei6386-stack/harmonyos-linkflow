# LinkFlow 无签名 API 26 HAP 可复现构建、校验与升级回退手册

适用分支：`develop` · 目标平台：HarmonyOS 7.0（API 26 / ARM64）· 构建工具：DevEco Studio 26.0.0 Release（`hvigorw` / `ohpm`）· 许可证：`GPL-3.0-or-later`

> **安全边界**：本仓库及 `develop` 分支**严禁**存放调试签名包（`.p12` / `.cer` / `.p7b`）、`signingConfigs` 凭据、真实节点配置、订阅链接、设备序列号或原始日志。所有签名、测试安装与商店发布流程均在开发者本机独立完成。

---

## 1. 构建前置与源码核对

1. 拉取目标提交并确认工作区干净（无本地签名文件或调试残留）：
   ```bash
   git fetch origin develop
   git checkout develop
   git status --short
   ```
2. 执行仓库离线门禁与 Go 核心验证（云端与本机均一致可执行）：
   ```bash
   python3 scripts/verify_stage1.py
   python3 scripts/verify_stage2.py
   cd core/linkflow-singbox && go vet ./... && go test -race -count=1 ./...
   ```
3. 确认已应用 `ohos-go` 19667c7 FD 泄漏修复并编译 `libsingbox.so`（详见 [`docs/stage2-architecture-and-toolchain.md`](stage2-architecture-and-toolchain.md) 与 `scripts/build_singbox_ohos.sh`）：
   - 核对 `core/toolchain.lock.json` 与 `core/patches/ohos-go-19667c7-fd-leak.patch` 校验值。
   - 确认 `app/entry/libs/arm64-v8a/libsingbox.so` 已由修复后的工具链产出且不含未跟踪临时文件。

---

## 2. 无签名 API 26 HAP 可复现构建步骤（本机 DevEco Studio 26）

> **当前云端环境状态**：云端 Linux VM 不包含 DevEco Studio 26 / HarmonyOS SDK / `hvigorw` / `ohpm`，因此以下命令**待在本机 DevEco Studio 26 环境执行验证**。

1. 安装依赖（无签名配置改动）：
   ```bash
   cd app
   ohpm install --all
   ```
2. 分别构建 **无签名 Debug** 与 **无签名 Release** HAP：
   ```bash
   # Debug（允许打开隔离的 ProbeDebugPage 工程诊断入口）
   hvigorw clean --no-daemon
   hvigorw assembleHap -p product=default -p buildMode=debug --no-daemon

   # Release（正式界面完全隐藏工程调试入口；版本号按包真实读取，不硬编码）
   hvigorw assembleHap -p product=default -p buildMode=release --no-daemon
   ```
3. 核对产物位置与命名（默认输出在 `app/entry/build/default/outputs/default/`）：
   - `entry-default-unsigned.hap`（分别按 `debug` / `release` 归档到本机发布目录，切勿提交到 Git）。

---

## 3. 校验值与对应源码归档（GPL-3.0-or-later 合规）

每次产出候选构建包时，在仓库外独立归档目录生成以下元数据（绝不提交到 `develop`）：

1. **产物 SHA-256 校验值**：
   ```bash
   sha256sum entry-default-unsigned.hap > entry-default-unsigned.hap.sha256
   ```
2. **对应源码与许可证清单核对**：
   - 记录精确提交 SHA：`git rev-parse HEAD`
   - 生成与该构建严格一致的对应源码包：
     ```bash
     git archive --format=tar.gz --prefix=harmonyos-linkflow-$(git rev-parse --short HEAD)/ HEAD \
       -o harmonyos-linkflow-src-$(git rev-parse --short HEAD).tar.gz
     sha256sum harmonyos-linkflow-src-*.tar.gz
     ```
   - 确认仓库包含且完整对应：
     - [`LICENSE`](../LICENSE)（GPL-3.0-or-later）
     - [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md)
     - [`third_party/licenses/`](../third_party/licenses/)（sing-box、MIT 离线规则包及全部第三方声明）
     - `core/patches/ohos-go-19667c7-fd-leak.patch` 与 `core/toolchain.lock.json`

---

## 4. 原位覆盖升级与安全回退步骤

### 4.1 升级前保护清单
- 用户在「设置 → 加密备份与恢复（不含凭据）」可按需生成一份 PBKDF2-SHA256 + AES-256-GCM 加密备份，保存主题、语言与分流偏好（默认不含节点凭据与订阅地址）。
- 升级前若存在活动 VPN 会话，建议先点击首页断开按钮并确认回到「未连接」；即使直接覆盖安装或强停，冷启动也会执行系统 VPN 核对并清理过期会话快照，绝不闪现假连接。

### 4.2 原位升级核验（保留用户配置，不扩大分流范围）
1. 在本机使用自有测试签名对新无签名 HAP 签名并执行覆盖安装（保留应用数据目录与系统 Asset Store）。
2. 冷启动核对以下 5 项：
   - `linkflow_profiles_v1.json` 节点列表及系统安全存储凭据完好可读。
   - `linkflow_split_tunnel_v2.json` 已选应用、模式、直连/代理手动域名及按应用指定节点无损保留，**不静默扩大范围**。
   - `linkflow_settings_v1.json` 主题、语言、低功耗、自动重连设置无损保留。
   - 若覆盖安装前 VPN 已退出，首页冷启动先显示「正在核对」，核对后落到「未连接」，不残留旧「已生效」标签。
   - Release 包内确认「工程探针调试入口」完全不可见，且关于页版本号与 `app.json5` / 包管理器真实版本一致。

### 4.3 安全回退步骤
1. 若新版本出现异常，先在系统设置或应用内安全断开 VPN，确认无残留隧道路由。
2. 切回上一个已验证稳定提交（例如 `git checkout <last-known-good-sha>`），重新构建同签名 HAP 并覆盖安装；或卸载后重新安装旧版并通过加密备份恢复设置与分流偏好、再重新导入节点。
3. 切勿通过删库或重置应用数据绕过升级问题；回退前先通过「设置 → 脱敏诊断导出并预览」保留脱敏现象记录以便复盘。

---

## 5. 明确未在本环境验证项
- DevEco Studio 26 `ohpm install` 与 `hvigorw assembleHap`（Debug / Release）无签名构建。
- `@kit.CryptoArchitectureKit` 真机 PBKDF2 + AES-256-GCM 加密备份与恢复实机调用。
- 折叠屏、平板、横屏及 1.5x 系统大字体的真机视觉与触控检查。
- 桌面卡片与实况窗的系统级真机渲染（当前提供状态/降级适配层并标注待真机验证）。
- 10 轮连续切网与 2 小时 / 8 小时四组拔线对照长测（详见 [`tests/stage2/templates/`](../tests/stage2/templates/)）。
