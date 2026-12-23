# mini-box：VLESS 普通 TLS、WebSocket 与 gRPC

2026 年 12 月 23 日，本地离线验证。基线为 develop 的 c2d5214。未安装到手机，未编译 ArkTS 与鸿蒙动态库，未提交。全部节点、密钥和域名均为合成数据。

## 原因

c2d5214 的 mini-box 只认带 REALITY 的 VLESS。App 的判断、Go 的文档校验和拨号三处都没有普通 TLS、WebSocket 和 gRPC，所以这些节点只能用 sing-box。

## 现在能运行的 VLESS 节点

| 安全层 | TCP | TCP + Vision | WebSocket | gRPC |
| --- | --- | --- | --- | --- |
| 普通 TLS（校验证书，可带浏览器指纹和 ALPN） | 新增 | 新增 | 新增，含早期数据 | 新增 |
| REALITY | 原有 | 原有 | 不支持 | 新增 |

TCP 与 UDP（XUDP）都可用，也可以作为分流里“服务指定的其他节点”。

仍由 sing-box 运行：不带 TLS 的 VLESS、REALITY + WebSocket、WebSocket 或 gRPC 里再套 Vision、httpupgrade、http、跳过证书校验、gRPC 服务名含字母数字和 `._-` 以外字符的节点，以及 Trojan 和 VMess 的 gRPC。默认内核仍是 sing-box。

丢失 REALITY 公钥的节点判为无效，不会退成普通 TLS。

## 设计

- 每条连接单独拨号，没有共享会话。空闲时不发心跳，没有常驻计时器；只在服务器主动询问（HTTP/2 ping）时回答。
- gRPC 没有用 sing-box 自带的客户端：它不支持写超时和半关闭，且每条没人读取的连接最多占 4 MiB。改为在同一个 `golang.org/x/net/http2` 上写一层，窗口限为 1 MiB。请求行、请求头和消息格式与 sing-box 的客户端逐项比对一致。
- `go.singbox.mod` 直接列出 `golang.org/x/net v0.58.0`。这是 sing-box 本来就要求的版本，没有新增模块。

| 每条 gRPC 连接的内存（本机，含测试对端） | sing-box 客户端 | 现在 |
| --- | --- | --- |
| 应用停止读取时 | 4256 KiB | 1119 KiB |
| 空闲时 | 未测 | 68 KiB |

两列用的测试对端不同，只能看数量级。关闭后没有遗留协程。

## 过程中发现并修复

- 主节点为 REALITY + gRPC 时，App 写出的文档漏了 gRPC 字段，会按普通 TCP 去连。已补上，并新增用例核对每个节点的每个字段都写进文档。
- 给 REALITY 设置的 ALPN 在库里不起作用，线上始终是浏览器自己的列表（含 h2）。已删掉这个无效设置，用例改为检查线上的 ClientHello。

## 改动的既有用例

- “VLESS 走普通 TLS 要被拒绝”改为“可以运行”，这正是本次的功能。跳过证书校验和不带 TLS 的情形仍要求拒绝。
- “REALITY + gRPC 要被拒绝”原来的样本带 Vision，仍被拒绝，名称改为说明这一点。
- `simple_routing_ui` 里一个 WebSocket 样本缺少必填的路径和主机，已补全，断言不变。

## 结果

| 检查 | c2d5214 | 现在 |
| --- | --- | --- |
| 新节点表，App 侧（9 项） | 3 通过，6 失败 | 9 通过 |
| 新节点表，Go 侧 | 12 个新节点全部被拒绝 | 通过 |
| 应用层全部 Node 用例 | — | 1304 通过 |
| verify_stage1.py、verify_stage2.py | — | 通过 |
| Go：engine、minitun、mini-box 全部包 | 通过 | 通过 |
| Go：不带标签、不带 uTLS、带 QUIC 三种构建 | — | 通过 |
| 真实 Linux TUN，含 VLESS 的 TLS、WebSocket、gRPC | — | 通过 |

- 对端是 sing-box 的 VLESS 与 gRPC 服务端和真正的 REALITY 服务端，覆盖上传、下载、半关闭、UDP、证书不符、错误 UUID、取消和中断。
- gRPC 逐帧用例覆盖压缩、错字段、长度不符、截断、失败状态、404、超时、对端不收数据时的关闭。
- 模拟时钟下静默 8 小时，发送 0 帧。这不是耗电数据。
- 故意改坏 9 处源码，用例全部报错。
- 竞态检测：新增部分重复 6 轮无问题。AnyTLS 用例在未打补丁的 `sing-anytls` 上偶发一次库内竞争；换成发布构建使用的补丁版后 42 轮为 0。竞态构建不含 Vision，Vision 只在普通构建里测过。

## 剩余风险

- 没有 DevEco，ArkTS 未编译。鸿蒙动态库也未构建，模块版本只在本机用同版本核对过。
- 没有连接过真实节点。不同服务端对 gRPC 路径和空服务名的处理可能不同。
- 每条 gRPC 连接都要一次 TLS 握手，短连接很多时比共享会话多耗一些流量和电量，换来待机时没有会话要维持。
- 真机要测：三种节点的连通、锁屏 30 分钟与整夜、扩展进程内存。

## 命令

```bash
node --test tests/stage2/minibox_named_ss_vmess.test.mjs tests/stage2/minibox_vless_reality.test.mjs
```

Go 用例在 `core/linkflow-singbox` 下，用发布构建的标签运行 `go test ./pkg/engine ./pkg/minitun`。真实 TUN 用例要放在 `unshare -Urn` 里。
