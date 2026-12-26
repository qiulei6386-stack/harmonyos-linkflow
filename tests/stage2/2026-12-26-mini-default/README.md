# MINI-BOX 默认选核、分流和连接稳定性验证

2026 年 12 月 26 日 · [开发源码 82bf1dd](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/82bf1dd7a2809c301849af913f0810859bdc376c) · [完整源码补丁](mini-box-default.patch) · [构建与验证记录](validation.json) · [文件校验值](SHA256SUMS)

**新装且配置兼容时，自动模式优先启动 MINI-BOX。** 已保存的旧用户选择不变。已完成电脑端测试与 HarmonyOS ARM64 未签名构建。以下分开记录早前手机实测和本轮源码的验证，不能用前者替代后者。

## 首次使用与升级

| 情形 | 预期行为 |
| --- | --- |
| 同意隐私政策后首次打开，客户端目录为空且无设置 | 保存「自动」。启动前检查内核能力标记、主节点、规则、指定出口、备用节点和原生配置。全部兼容时用 MINI-BOX。 |
| 自动模式遇到不支持的规则、节点组合或内核库 | 保留可用的 sing-box 配置。共同校验未通过时停止连接，不因优先 MINI-BOX 而省略分流规则或备用节点。 |
| 已有旧设置、仅有旧节点或本机备份恢复 | 原选择优先。旧设置没有选核字段时沿用 sing-box。备份不覆盖本机的内核选择。 |
| 手动指定内核 | 断开连接后才能变更。指定 MINI-BOX 而配置无法运行时返回提示，不自动换核。 |
| 已自动选中 MINI-BOX 的会话重试 | 复用仍在内存的会话方案。备选数量或顺序与基准配置不一致时明确失败，不清空备选继续启动。 |

首次使用以本地数据判断。旧安装从未留下文件或已清空数据时也会视为新装。目录不可读、已有文件或初始化保存失败时采用保守行为。界面显示的是偏好。系统已结束会话且旧方案已被清理后，自动模式重新建连会再次检查当前配置，不能保证跨进程始终选择同一内核。

[独立 Go 模块](https://github.com/qiulei6386-stack/harmonyos-linkflow/tree/82bf1dd7a2809c301849af913f0810859bdc376c/core/mini-box)的规则判断、DNS 缓存和出口选择由 LinkFlow 自主研发。用 `go list -deps ./...` 核对，独立模块只依赖标准库和模块内代码。完整应用还使用 gVisor 以及 sing、sing-shadowsocks2、quic-go 等协议组件，保留 sing-box 兼容内核。

## 手机实测的边界

[前一轮报告和三项修复](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/67a5d893da3d13e6ab85f56ced91adacb71bb5f7/tests/stage2/2026-12-26-mini-tail/README.md)记录了发送与确认交错、DNS 排队超时和 ECH 外层名称误直连的修正。[真机记录及脱敏采样](https://github.com/qiulei6386-stack/harmonyos-linkflow/blob/67a5d893da3d13e6ab85f56ced91adacb71bb5f7/tests/stage2/2026-12-26-mini-tail/device/README.md)来自更早的 cf5ece5，未包含这些修复。

该次约 30 分钟。只主动用华为浏览器访问三个公开页面，均见正文和双向流量，未独立核对出口。隧道下行累计约 38 MB，超过小页面预期，具体来源未确认。恢复原配置和连接后，锁屏 12 分钟内 13 次采样均观察到同一 VPN 进程、系统隧道和相同会话回执。会话回执可能沿用休眠前的快照。USB 供电期间未验证唤醒后首个请求、半小时后台任务、超过此前约一小时的断联点或拔电耗电。

## 本轮优化和代价

| 项目 | 结果与限制 |
| --- | --- |
| [四核智能分流回放](reroute/README.md) | 4,860 项中出口选择与基线一致，仍有 5 项未观察到出口。MINI-BOX 的 773 个计分样本中，国内 296/301 直连，境外 472/472 经节点。一个国内样本的节点 DNS 请求从 1 次变成 2 次，原因待查。 |
| [DNS 单地址应答](route/README.md) | 省去单条 A 或 AAAA 应答的临时映射。智能规则单地址结算的配对用时下降 42.73%，缓存命中下降 39.92%。普通域名判断增加 2.59%。这里只计处理时间。 |
| [TCP 失联与 AnyTLS 复用](watch/README.md) | 避免主动关闭被算作超时、重复报失、关闭已被重新使用的空闲连接及旧节点的探测结果影响新节点。六类交错均已复现，相关专项共通过 1,200 次竞态测试。 |
| [UDP 闲置计时](udp/README.md) | 到期时重新核对最后活动，合并连续收包的计时器重设。普通 UDP 60 秒、已识别的 443 端口 QUIC 30 秒不变。4,096 包突发耗时下降 12.89%，两包场景增加约 0.19 微秒。 |
| [TLS 测试节点隔离](tls/README.md) | 修复模拟节点共享票据开关导致的交叉影响。生产环境的 TLS 缓存和校验逻辑未改。 |
| [短连接与 40 并发](performance/README.md) | 单连接连续 8 次回包的模拟分配从 25 次减至 2 次。开启 TLS 票据后，24 对场景中整页 P50 降低 5.91%，16 对更快。串行 P95 增加 1.15%、P99 增加 6.09%，分别仅 11 对、10 对更快。 |

耗时变化为逐对计算百分比后取中位数。[配对原始值和汇总说明](performance/README.md)还列出分别求中位数的结果。当前不能认定短连接慢请求已解决。单请求 CPU 配对变化 +0.28%，并发每页 CPU +0.84%。没有新增周期网络探测，未证实手机更省电，也未确认历史锁屏断联的唯一原因。

## 验证与复核

- 在 [67a5d89](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/67a5d893da3d13e6ab85f56ced91adacb71bb5f7) 的干净副本执行 `git apply --index mini-box-default.patch` 后，`git write-tree` 与源码提交的树相同。完整补丁含 29 个文件。各子目录中的局部复现补丁用于单项诊断，无需再叠加。
- 原工作目录含先前构建的未签名包，因此改在纯源码副本运行 `python3 scripts/verify_stage1.py` 和 `python3 scripts/verify_stage2.py`，两项均通过。首轮有 64 项测试默认新装即 sing-box，实际启动了 MINI-BOX。双核用例现显式选择待测内核，保留对启动配置的检查。另加 4 项不操作选核控件的启动用例，覆盖新装、旧版无字段和两个旧版手动选择。最终 280 组共 2,102 项应用测试全部通过，无跳过。模拟系统与原生桥接不能代替手机。
- [Go 结果](suite.json)按顶层用例计。独立模块普通和竞态各通过 285 项，minitun 各通过 93 项。engine 竞态三组互不重复，覆盖 363 项，361 项通过、2 项按构建或子进程条件跳过。普通构建另验崩溃报告父子流程和 Vision 结束行为，均通过。Go vet 覆盖独立模块、engine、minitun 与 libsingbox。专项重复执行次数不加入总数。
- 应用套件用 `node --test --test-concurrency=3 tests/stage1/*.test.mjs tests/stage2/*.test.mjs tests/stage2/2026-12-23-midday-retention/midday.test.mjs`。复核公开性能数据可在本目录运行 `python3 performance/verify.py`。
- HarmonyOS ARM64 原生库通过 ELF 检查，去符号后的库与最终未签名 HAP 内对应文件逐字节相同。构建与测试摘要见 [validation.json](validation.json)。未上传安装包、设备原始日志、真实节点、凭据、用户页面或签名资料。

**下一轮真机**　先比较干净安装和保留偏好的升级，再测兼容与不兼容配置、备用节点、锁屏超过一小时后的首个请求及同条件拔电对照。
