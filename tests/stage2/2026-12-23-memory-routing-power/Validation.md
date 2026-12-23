# 内存、智能分流和省电（2026-12-23，基于 c2d5214，未提交）

只做了离线测试、模拟时钟和本机回环。没有操作手机，没有用真实节点、签名或订阅，没有下载、提交或推送。
**ArkTS 和 HarmonyOS 动态库没有在这里编译。下面的内存数字来自 Linux arm64，不是手机。**

## 1. 保活：核心库瘦身

- **原因**：sing-box 的 `include` 包把所有协议都链接进来（SSH、Tor、ShadowTLS、Snell、WireGuard、gRPC、protobuf、若干服务端），App 的配置根本写不出它们。这些代码和初始化数据一直占着 VPN 进程的内存。两次夜间断线都是系统以 LowMemoryKill 结束 VPN 进程。
- **改动**：`registry_singbox.go`、`registry_quic_singbox.go`、`registry_quic_stub_singbox.go` 只登记 App 会写的类型；`backend_singbox.go` 改用它们。`with_wireguard` 已无作用，从 `build_libsingbox_ohos.sh` 和 `sing-box-lock.json` 去掉。
- **防漏**：`singbox_app_documents.test.mjs` 对照源码里的类型清单，每种类型至少写一份配置到 `testdata/app_documents.json`；Go 的 `TestAppDocumentsOpen` 逐份打开。以后加了协议却忘记登记，测试会失败。

同一台 Linux、真实 TUN、各跑 3 次的平均值（发布标签去掉 `with_wireguard`，两边相同）：

| | 改前 | 改后 |
|---|---|---|
| 动态库 | 44.2 MB | 26.4 MB |
| sing-box 运行，RSS | 38.8 MiB | 29.0 MiB |
| sing-box 熄屏，RSS | 38.1 MiB | 28.7 MiB |
| sing-box 运行，其中匿名内存 | 13.7 MiB | 11.0 MiB |
| mini-box 运行，RSS | 36.4 MiB | 27.4 MiB |

减少的大部分是可回收的代码页，匿名内存约少 2.7 MiB。手机上能少多少、能否避免被系统结束，要在手机上测。**不能说系统回收已解决。**

## 2. 智能分流：不带网站名的连接（默认内核 sing-box）

- **原因**：连接没有网站名（无 SNI）或只露出门面域名（ECH）时，sing-box 只按地址判断。App 没有让它记住“刚才哪个域名解析到了这个地址”。
- **复现**：用 App 自己写的配置和规则，只把出口和解析器换成替身（`singbox_nameless_flow_test.go`）。改前两种策略合计 10 处走错（下面的取舍另算 1 处）。都是不带网站名的连接：指定服务落在国内地址段时直连；“仅指定服务”模式下任何地址都直连；为某个服务单独指定的节点不生效；ECH 同样走错；用户设为直连的网站被送去代理。
- **改动**：`ProfileConfigManager.ets` 在带分流规则的配置里写 `dns.reverse_mapping: true`。改后 0 处走错，目标地址不变，自带网站名的连接仍按自己的名字走。
- **取舍**：两个网站共用一个地址、连接又不带名字时，按最后解析的那个走（测试里写明了）。以前“海外走代理”模式下，这种连接在境外地址上总走代理；现在若最后解析的是直连网站，就会直连。
- **做不到的**：App 自己用加密 DNS、绕过隧道解析时，内核不知道域名，仍按地址判断。记忆只保留到 DNS 记录过期。

## 3. 智能分流和省电：mini-box 的 DNS 记忆

- **原因**：“没有这种记录”和 HTTPS 记录从不保存，浏览器每次都要经节点重新问。保存的有效期用的是设备休眠时会停的时钟，睡一夜后旧答案仍像刚存的。
- **改动**：`dns_cache.go`。HTTPS/SVCB 按记录有效期保存；“没有”按域名区的 SOA 保存，最多 1 分钟，没有 SOA 不存；失败从不保存；有效期改用墙上时钟，时钟被拨回超过 1 分钟则作废。
- **结果**：同一问题连问 4 次，改前向解析器问 4 次，改后 1 次；解析器故障时仍每次都问。sing-box 自己的缓存原本就这样，不受影响。

## 4. 省电：锁屏传输结束后更快降档

- **原因**：锁屏传输时检查间隔逐步拉长到 5 分钟，而且只看“这段时间总共走了多少”。刚停也算还在传；每分钟一条推送就能一直不降。
- **改动**：`traffic_wake.go` 记下最后一次有效流量的时间，`controller.go` 在原有检查里使用。没有新增常驻定时器。可疑时补一次 20 秒后的检查，两次常规检查之间最多一次。
- **结果**（模拟时钟，只是计数，**不是耗电**）：

| | 改前 | 改后 |
|---|---|---|
| 传输停止后多久降档，最长 | 9 分 20 秒 | 4 分 21 秒 |
| 之后每分钟一条推送 | 2 小时内没有降 | 扫过 60 种时刻，最长 9 分 41 秒 |
| 11 种场景的检查次数合计 | 107 | 54 |

1 kB/s 的慢速下载、弱网、视频和 1–19 秒一阵的突发流量都不会被误降档；突发流量每小时最多 28 次检查。

- **改了一条旧测试的场景**：`TestPowerSaveTransferQuietBudget` 原来只在开头发一次数据，却要求 20 秒后仍算在传，这正是要去掉的滞后。现在让第一段真的有持续流量，所有断言保留。

## 检查结果

- Go：默认、精简、完整、QUIC 四种构建全部通过；mini-box 各包通过；真实 Linux TUN 5 项通过。
- 竞态检查：引擎 175 项和 mini-box 0 处竞态（AnyTLS 用发布时的补丁版）。
- Node 1307/1307；`verify_stage1.py`、`verify_stage2.py` 通过；`git diff --check` 干净。
- 故意改坏 12 处，全部被测试抓到。其中 1 处起初漏网，因此收紧了测试。

## 需要 Codex 集成时留意

- 本轮动了 Go 核心的 `controller.go`、`traffic_wake.go`、`backend_singbox.go`、`backend_mini.go`、`dns_cache.go`。没有动 `onMemoryLevel`、`vpn_pressure.test.mjs` 和内存压力回调。
- 省电的 App 部分（锁屏传输发送 `screen_off_active`）c2d5214 已有，没有重复应用。

## 真机待测

1. 新旧两版各连同一节点，稳定后比较 VPN 进程的 RSS 和 RssAnon。
2. 锁屏 30 分钟和过夜，看是否仍有 LowMemoryKill。
3. sing-box 和 mini-box 各把常用节点协议连一遍，确认瘦身没有漏掉类型。
4. “仅指定服务”模式下打开指定服务和国内网站，确认出口。
5. 锁屏下载后停止，看多久回到 `screen_off`；拔电过夜比较耗电。
