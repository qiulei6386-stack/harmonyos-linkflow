# LinkFlow 第三方组件与开源许可证声明（Third-Party Notices）

本项目在阶段二依据技术选型确认采用 **路线 A（`sing-box` + 内置 TUN）**，整体项目遵循 **GPL-3.0-or-later**（完整许可证正文见根目录 [LICENSE](LICENSE)）。

若项目未来对外分发（包括个人/公开 HAP 安装包、源代码包或衍生版本），必须严格履行 GNU GPLv3 第 2、4、5、6 条义务：保留所有版权与许可证声明、提供完整对应源码（含构建脚本与 OpenHarmony 适配补丁），并不得加入额外闭源限制。

---

## 1. 核心与依赖清单（已锁定版本）

| 组件 | 上游仓库 | 锁定版本 / Tag | 锁定 Commit SHA | 许可证 | 用途说明 |
| --- | --- | --- | --- | --- | --- |
| **sing-box** | `https://github.com/SagerNet/sing-box` | `v1.14.9` | `45705f2fd5aaece9b64ee55802b5ec04e658c6a0` | `GPL-3.0-or-later` | 代理协议栈、内置 `sing-tun`、DNS 路由与配置引擎 |
| **sing-tun** | `https://github.com/SagerNet/sing-tun` | `v0.9.7-0.20261210153310-9920e8469dfc` | 同 module pseudo-version | `GPL-3.0-or-later` | 接管系统 VPN 返回的 TUN 文件描述符并运行 gVisor/System TUN 栈 |
| **sing** | `https://github.com/SagerNet/sing` | `v0.9.7-0.20261206004712-46da6330808e` | 同 module pseudo-version | `GPL-3.0-or-later` | `sing-box` 基础网络原语、控制接口与异常工具 |
| **ohos-go 工具链** | `https://github.com/star4277/ohos-go` | `v1.26.5-beta1` | `19667c7abfc332f848b5bd1f293e4aeb0e9991a9` | `BSD-3-Clause` | 提供 `GOOS=openharmony` `GOARCH=arm64` 及 musl 兼容 **TLSDESC** 动态库编译支持 |
| **Mozilla CA Roots** | `with_embedded_certificate` / Mozilla NSS |随 `sing-box v1.14.9` 构建标签内嵌 | - | `MPL-2.0` | 在 HarmonyOS 沙箱缺少 Go 系统根证书目录时提供 TLS CA 校验 |

> **禁止事项**：
> - `sing-box` LICENSE 附加条款要求衍生作品**不得未经许可使用 `sing-box` 名称或暗示官方关联**，本工程对外部二进制与界面统一命名为 **`LinkFlow`** / `libsingbox.so`（仅内部适配桥接标识源码来源），严禁冒用 `sing-box` 官方品牌发布。
> - 本仓库**绝不提交**真实订阅、代理凭据、私有节点域名/IP、私钥、本地签名证书及未审计的二进制产物。

---

## 2. 适配补丁与对应源码约定

- 本期桥接代码位于 [core/linkflow-singbox/](core/linkflow-singbox/) 与 [app/entry/src/main/cpp/](app/entry/src/main/cpp/)，通过标准 `adapter.PlatformInterface` 与 cgo C-ABI 对接，**尽量避免修改 `sing-box` 上游核心文件**。
- 如后续真机测试确需对上游 `sing-box` 或 `ohos-go` 施加源码补丁，所有 `.patch` 文件与 SHA-256 校验值必须放入 [third_party/patches/](third_party/patches/) 并同步登记至 [third_party/sing-box-lock.json](third_party/sing-box-lock.json)。
