# 12 月 23 日午间合并与复核

[故障时间线](README.md) · [分组结果](results.csv) · [可回放的源码补丁](linkflow-midday.patch) · [上午已合入的补丁](../2026-12-23-overnight-retention/linkflow-retention.patch)

本次从 [c2d5214](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/c2d52145197aa5269e21a7668e76cf4dd5bdaebb) 合并。故障设备运行的是上一晚的版本。当天 11:49 的进程回收发生在安装本次改动前。尚无新版在手机上长时间锁屏、恢复或耗电的结论。

## 修改和验证范围

- 扩展缩减启动时加载的依赖，清理不可恢复的会话引用和监听器。首次拒绝 VPN 授权时，在等待资源销毁前取消恢复资格，防止旧命令触发第二次连接。临时错误仍可恢复。
- 低内存预警被内核拒绝时，保留后续更严重预警的处理机会。已有清理冷却和活动连接保护仍然生效。详见[预警回归](../vpn_pressure.test.mjs)。
- 精简内核加载的协议组件，更新 VLESS 传输兼容性，补充两套内核的休眠、失效连接和断网恢复处理。测试数据中的节点和协议字段为程序构造的样例。
- 两套内核在处理直连域名和节点域名时可使用系统网络的解析器回退。本地名称优先使用当前网络的解析器。节点解析会拒绝私网、回环等不合规地址，包括混合应答，普通内网站点保留原有访问能力。网络提供方可能看到通过其解析器查询的域名。详见[解析范围与限制](../2026-12-23-network-resolver/Validation.md)。
- [午间离线回放](midday.test.mjs)验证通知延迟与旧快照纠正。APP_KILLED 通知有可能在用户再次打开应用后才送达，不能用它来保证后台立即重连。没有引入强制拉起逻辑。

## 合并复核

在 macOS arm64 使用 Node 24、Go 1.26.12、DevEco Studio 26 和本地 ohos-go 工具链。完整源码补丁含 97 个文件，涵盖应用、内核、依赖声明和测试。将补丁应用于干净基线后，重新生成的补丁逐字节一致。故障记录、回放脚本和专项说明在同一提交中单独提供。

| 验证范围 | 本次观察 |
| --- | --- |
| 两阶段静态检查 | 全部通过，保留历史真机档案 |
| 应用层和午间回放 | 1,326 通过，0 失败，0 跳过 |
| 首次拒绝授权的扩展专项 | 补测后修正前 3 项失败，修正后 28 项通过，含父用例 |
| 节点 DNS 校验 | 新增 6 个场景中原先 4 个失败，修正后全部通过，directdns 另做 50 轮竞态检查 |
| 共享引擎、minitun | 常规与竞态检查各 249 个顶层用例通过，各跳过 1 个由父用例启动的 TestCrashReportChild |
| mini-box 独立模块 | 竞态检查 195 个顶层用例通过 |
| Go 静态检查 | 双内核 go vet 通过 |
| 本机编译 | HarmonyOS arm64 动态库通过 TLSDESC、freeifaddrs 和 C ABI 检查。正式包名的离线 debug HAP 预编译成功 |

常规、竞态、专项有交集，不相加。此前沙箱禁止绑定本地回环端口，已在允许本机回环的环境复测。Linux 专项的时间来自下方分项记录，macOS 没有运行 Linux 专用的 TUN 用例。编译仍有 ArkTS 警告和版本格式提示。未签名 HAP 的 SHA-256 为 `7081aa6e110bf657cb9cd95222515cc0461d7fa10bb956fa9a3e9154a8710199`。签名及设备资产不在仓库内。

此前安装包和此次预编译包内同一架构的 libsingbox.so 分别为 47,431,096 和 28,969,816 字节。此处仅比较二进制文件大小，无法推算常驻内存或耗电。锁屏验收应至少覆盖本次 5 小时 27 分的运行跨度，记录扩展是否存活、系统回收时间、唤醒首请求和恢复结果。拔电对照单独执行。

## 专项原始验证记录

以下记录按各自开发时的环境和代码状态保留。“未提交”“未编译”描述当时的工作副本。合并后结果见上表。

- [VPN 扩展资源与回收](../2026-12-23-extension-retention/Validation.md)
- [内存、分流与省电](../2026-12-23-memory-routing-power/Validation.md)
- [休眠和唤醒](../2026-12-23-sleep-sessions/Validation.md)
- [QUIC 会话恢复](../2026-12-23-lost-session/Validation.md)
- [mini-box 会话恢复](../2026-12-23-mini-box-lost-session/Validation.md)
- [TCP 连接失效](../2026-12-23-tcp-lost-connections/Validation.md)
- [VLESS 传输](../2026-12-23-vless-transports/Validation.md)
- [网络 DNS 回退](../2026-12-23-network-resolver/Validation.md)

## 离线回放

在仓库当前提交根目录运行以下命令。只在需要回放补丁时另建 c2d5214 的干净副本，勿在已合并版本重复打补丁。

```sh
python3 scripts/verify_stage1.py
python3 scripts/verify_stage2.py
node --test --test-concurrency=5 tests/stage1/*.test.mjs tests/stage2/*.test.mjs tests/stage2/2026-12-23-midday-retention/midday.test.mjs
(cd core/mini-box && go test -race ./...)
(cd tests/stage2/2026-12-23-midday-retention && shasum -a 256 -c SHA256SUMS)
```

共享引擎使用 go.singbox.mod、仓库锁定的 sing-box 及 prepare_anytls.py 生成的独立依赖副本。启用 singbox、with_gvisor、with_quic、with_utls 和 with_embedded_certificate 标签，分别对 pkg/engine 和 pkg/minitun 运行普通测试和竞态测试。本地回环检查不需要实际节点。
