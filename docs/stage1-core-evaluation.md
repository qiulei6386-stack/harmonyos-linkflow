# 阶段一：成熟开源网络核心评估报告

> **评估原则**：不假设任何开源核心已原生兼容 HarmonyOS 7.0（API 26）；严禁自行重写密码学协议；重点核查源码许可证、工具链兼容性、安全维护、内存/功耗表现与按应用/规则分流适配成本。

---

## 1. 候选核心横向对比

| 评估维度 | **sing-box** | **Xray-core + hev-socks5-tunnel** | **mihomo (Clash.Meta)** | **boringtun / wireguard-go** | **shadowsocks-rust / leaf** |
| --- | --- | --- | --- | --- | --- |
| **实现语言** | Go | Go (`Xray-core`) + C (`hev-socks5-tunnel`) | Go | Rust (`boringtun`) / Go (`wireguard-go`) | Rust |
| **源码许可证** | **GPL-3.0-or-later**（强传染 Copyleft） | `Xray-core`: **MPL-2.0**（文件级）；`hev-socks5-tunnel`: **MIT** | **GPL-3.0**（强传染 Copyleft） | `boringtun`: **BSD-3-Clause**；`wireguard-go`: **MIT** | `shadowsocks-rust`: **MIT**；`leaf`: **Apache-2.0** |
| **支持配置与协议广度** | 极广（SS、Trojan、VLESS、VMess、Hysteria2、WireGuard、TUIC、Reality 等） | 极广（VLESS/VMess/Trojan/SS/WireGuard/Hysteria2/Reality/XHTTP） | 极广（Clash YAML、策略组、Rule-Provider、多协议） | 仅 WireGuard 协议 | 较窄（SS / 部分基础代理；`leaf` 支持少量规则与协议但维护较慢） |
| **TUN 数据面方式** | 内置 `sing-tun`（gVisor / System stack）直接接管 TUN fd | 需搭配 `hev-socks5-tunnel`（C）或 `tun2socks`（Go）通过本地 SOCKS5 中继 | 内置 TUN 栈 | 原生 TUN 包处理 | `smoltcp` 等用户态栈 |
| **HarmonyOS 编译与运行兼容性** | **非开箱即用**：官方 Go 无 `GOOS=openharmony`，且 musl `dlopen` 会因 Go `initial-exec` TLS 模型崩溃；需社区/自建支持 **TLSDESC** 的 OpenHarmony Go 工具链与小规模适配补丁 | `hev-socks5-tunnel` 为纯 C，可用 OHOS NDK `clang` 直接编译；`Xray-core` 仍面临与 sing-box 相同的 OpenHarmony Go TLSDESC 编译门槛 | 与 sing-box 相同，依赖 OpenHarmony Go 工具链与平台适配补丁 | **Rust (`boringtun`)** 可直接用 OHOS NDK + `aarch64-unknown-linux-ohos` 编译，无 Go runtime TLS 障碍 | **Rust** 可直接用 OHOS NDK 交叉编译为稳定 `.so`，无 Go GC 与 TLS 问题 |
| **安全维护与密码学质量** | 活跃维护；底层使用 Go 标准库与成熟加密库（如 `utls`/`quic-go`/`circl`） | 活跃维护；密码学依托 Go `crypto/*` 与成熟生态 | 活跃维护；基于 Go 生态成熟库 | `boringtun`（Cloudflare）安全审计较好但上游迭代放缓；`wireguard-go` 成熟 | `shadowsocks-rust` 非常活跃，依赖 `ring`/`rustls`/`aws-lc-rs` |
| **24h 内存与功耗特征** | 中等（Go runtime 常驻 RSS 约 **25–55 MB**，需调优 `GOMEMLIMIT`/`GOGC` 减少后台唤醒与 GC 频率） | 中等偏低（`hev` C 数据面内存极低且高效，但 Go 核心 + 本地回环多一次进程内拷贝） | 中高（大型规则集/GeoDB 下 RSS 常达 **40–90+ MB**，手机端长期后台需严格裁剪规则缓存） | 极优（Rust 常驻 RSS 约 **5–15 MB**，无 GC 周期唤醒） | 极优（`shadowsocks-rust` 常驻 RSS 约 **8–20 MB**，延迟与功耗低） |
| **HarmonyOS 已知坑点** | OpenHarmony Go 端系统 CA 根证书列表可能为空，需显式打包 Mozilla 根证书；DNS 需强制路由进 TUN 并发起 bootstrap 防循环；禁止从远程热更 `.so`（必须随签名 HAP 打包） | 同左（Go TLS/CA 根证书/出站 Socket 绑定 `OH_NetConn_BindSocket`） | 同左，且完整 Clash YAML 解析/Provider 逻辑较重 | 协议过于单一，无法满足用户常见的多协议授权配置 | 协议覆盖不足以独立承载通用多协议客户端 |

---

## 2. 关键技术壁垒深度分析（不可假设开箱即用）

1. **Go 工具链的 HarmonyOS TLS / `dlopen` 障碍**：
   - 上游 Go 官方尚未合并完整的 `GOOS=openharmony` 支持；若强行使用 `GOOS=linux` 搭配 OHOS clang 编译为共享库（`.so`），HarmonyOS 的 musl 动态链接器在 NAPI `dlopen` 时会因 Go 运行时默认使用 `initial-exec` TLS 模型而直接崩溃。
   - **合规解决方案**：若阶段二选用 Go 系核心，必须采用支持 `GOOS=openharmony` 与 **TLSDESC** 的可审计 OpenHarmony Go 分支工具链，并将上游版本、Patch SHA-256、构建脚本与产物校验全部锁定在仓库构建流程中；**严禁绕过应用签名进行 `.so` 动态热下载替换**。
2. **出站物理网卡绑定与 DNS 解析防回环**：
   - 无论选择何种核心，核心创建的每一个出站 UDP/TCP Socket 均须通过 `VpnConnection.protect(fd)`（或进程级 `protectProcessNet()`）配合 HarmonyOS NetworkKit NDK `OH_NetConn_BindSocket` 显式绑定到经校验的非 VPN 物理网络（Wi-Fi / 蜂窝），否则在路由切换或双栈并发下极易产生“隧道流量回环进 TUN”导致断网与电量暴耗。
3. **系统根证书与时间/内存约束**：
   - 在原生 Go 编译产物中，HarmonyOS 沙箱环境可能无法直接读取系统 CA 证书目录；核心配置必须显式内嵌经审计的 Mozilla 根证书包（或通过 NDK 桥接系统证书校验），并在连接失败时给出清晰的证书/握手诊断原因。
4. **许可证合规要求**：
   - **若选择 `sing-box` 或 `mihomo`（GPL-3.0）**：最终分发的 LinkFlow 仓库及二进制衍生作品必须遵守 GPL-3.0 开源义务（提供完整对应源码、适配补丁及构建脚本），且不能闭源商业分发。
   - **若要求后续可保留独立/非 GPL 闭源模块灵活性**：**`Xray-core`（MPL-2.0）+ `hev-socks5-tunnel`（MIT）** 仅要求对修改过的 MPL 文件开源，对 ArkTS 上层界面与自有管理层无强传染要求；或针对单一协议采用 `MIT`/`Apache-2.0`/`BSD-3-Clause` 的 Rust 组件。

---

## 3. 阶段二选型建议与待确认决策清单

在进入阶段二编码前，结合“24 小时稳定后台运行、低功耗、合法支持用户授权配置、许可证清晰”四大目标，推荐按以下两个候选路线二选一（需在阶段一结束评审时最终定版）：

- **候选路线 A（协议与内置 TUN 生态最统一）**：**`sing-box`（固定版本 + 可审计 OpenHarmony Go TLSDESC 补丁集）**
  - **优势**：原生内置 TUN、DNS 劫持、多协议出站与连接流量统计，架构最紧凑，无需额外维护独立 C/Go `tun2socks` 进程间回环。
  - **前提**：项目须接受 **GPL-3.0-or-later** 开源许可证，并在阶段三重点压测 `GOMEMLIMIT` 与空闲 GC 唤醒功耗。
- **候选路线 B（许可证边界更灵活 + 数据面极低功耗）**：**`Xray-core`（MPL-2.0）+ `hev-socks5-tunnel`（MIT，纯 C 数据面）**
  - **优势**：TUN 转发层完全由纯 C (`hev-socks5-tunnel`) 借助 OHOS NDK 直接编译，转发开销小；MPL-2.0 允许上层 ArkTS/UI 保持独立许可边界。
  - **代价**：需维护一层 NAPI 桥接、本地 SOCKS5 中继生命周期与两套原生组件构建。

> **建议默认推进基线**：若仓库按要求作为公开可审计的开源/工程交付（或遵循 GPL-3.0 合规），推荐 **路线 A（sing-box）** 以减少跨组件中继损耗与内存占用；若对闭源/专有许可证隔离有硬性要求，则选择 **路线 B（Xray-core + hev-socks5-tunnel）**。**具体选型需在阶段二开始前由项目负责人拍板确认。**
