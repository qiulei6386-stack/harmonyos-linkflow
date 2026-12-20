# LinkFlow 无签名 HAP 构建、校验与回退

面向 HarmonyOS 7.0（API 26 / ARM64）与 DevEco Studio 26.0.0 Release。当前开发版为 `com.qiulei.linkflow`，版本 `1.0.0-beta.2`（`1000101`），尚未公开发布。无签名产物用于检查，安装到手机前需在本机签名。

## 1. 确认源码与工具链

在目标提交的干净工作区核对版本。以下命令从仓库根目录运行，需要备好 Node.js、Go、Python 3 和项目依赖。

```bash
git status --short
git rev-parse HEAD
python3 scripts/verify_stage1.py
python3 scripts/verify_stage2.py
node --test tests/stage1/*.test.mjs tests/stage2/*.test.mjs
(cd core/linkflow-singbox && go vet ./... && go test -count=1 -race ./...)
```

参照[工具链说明](stage2-architecture-and-toolchain.md)和[构建与真机验证手册](client-v1-build-and-verification.md)，设置 `OHOS_GO_BIN` 和 `OHOS_NDK_HOME`。核对[锁定信息](../third_party/sing-box-lock.json)和 [ohos-go 19667c7 FD 修复补丁](../third_party/patches/0001-ohos-go-19667c7-fix-net-ifaddrs-fd-leak.patch)。

```bash
bash scripts/build_libsingbox_ohos.sh
python3 scripts/verify_tlsdesc_elf.py --require-ifaddrs-fix app/entry/libs/arm64-v8a/libsingbox.so
```

## 2. 构建无签名产物

在已配置好 DevEco 工具路径的终端中运行。使用仓库内不含签名配置的工程。以下为 `hvigorw assembleHap` 指定模块和产品的完整命令。两种模式的 HAP 同名，每次构建后先在仓库外单独归档，再构建下一种。

```bash
cd app
ohpm install --all
hvigorw --mode module -p module=entry@default -p product=default -p buildMode=debug assembleHap --no-daemon
# 先归档 Debug HAP
hvigorw --mode module -p module=entry@default -p product=default -p buildMode=release assembleHap --no-daemon
# 先归档 Release HAP。如需检查发布格式，再构建 APP
hvigorw --mode project -p product=default -p buildMode=release assembleApp --no-daemon
```

- HAP 路径为 `app/entry/build/default/outputs/default/entry-default-unsigned.hap`。
- APP 路径为 `app/build/outputs/default/app-default-unsigned.app`。
- 解包核对包名、版本、ARM64 库、页面清单和权限，确认不包含工程调试页和入口。

## 3. 归档产物与对应源码

在各自产物归档目录生成校验值。Linux 可运行 `sha256sum entry-default-unsigned.hap`，macOS 可运行 `shasum -a 256 entry-default-unsigned.hap`。分别记录构建模式、精确提交 SHA、工具链及校验值。若有签名产物，请另行计算校验值。

在仓库根目录将已提交的源码归档到仓库外已有目录。先将 `ARCHIVE_DIR` 设为该目录的绝对路径。

```bash
revision=$(git rev-parse HEAD)
git archive --format=tar.gz --prefix="harmonyos-linkflow-$revision/" \
  -o "${ARCHIVE_DIR:?}/harmonyos-linkflow-src-$revision.tar.gz" HEAD
```

核实归档覆盖对应构建所需的源码、补丁和脚本，另行检查外部依赖。发布前复核 [GPL-3.0-or-later](../LICENSE)、[第三方声明](../THIRD_PARTY_NOTICES.md)及[离线规则许可](../third_party/licenses/)。签名材料、设备标识、真实配置、订阅和原始日志不入库。

## 4. 安装、升级与回退

### 选择安装目标

若需保留已有节点，只用与设备上原包名和签名相同、版本代码更高的本地副本覆盖升级。核对旧配置仍在，出现签名冲突时不要卸载。

两版桌面名称均为 **LinkFlow**，请按包名和签名区分。独立安装正式包不会覆盖旧版 `com.linkflow.harmonyos.probe`（`1.0.0-beta.1`）。新旧应用的数据、凭据和 VPN 授权互不继承。用匹配新包名和设备的本机签名独立安装，保留旧版。若需回退，断开新版后切回旧版即可。详见[两版并存与数据说明](package-name-migration-plan.md)。

### 后续同包名升级

1. 先断开 VPN。按需导出加密备份并保留原配置来源。备份仅用于偏好和分流，不包含节点凭据或订阅地址。
2. 核对包名、签名兼容性和版本代码再覆盖安装。检查节点与凭据可用、已选应用和规则保持原范围、语言与低功耗设置保留。检查冷启动后连接状态与系统一致，断开后不残留旧会话。
3. 若升级异常，先断开连接，保留脱敏诊断。使用经验证的源码构建符合系统升级要求的修复版。不要假定系统允许降级覆盖，也不要为排查问题而卸载应用或清空数据。

## 5. 实测范围

当前结果见[合并与验证记录](beta2-integration-verification.md)。以下项目需单独记录真机结果。

- 加密备份与恢复、桌面卡片与实况窗、折叠屏和平板、横屏和 1.5 倍系统字体的显示与触控。
- 10 轮连续切网及 2 小时和 8 小时四组拔线对照，参见[脱敏记录模板](../tests/stage2/templates/)。
