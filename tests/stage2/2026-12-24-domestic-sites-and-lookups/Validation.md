# 验证记录 · 国内网站少绕路，换网不丢查询

基线 `04c4c0adcd382abe0c005e61bbbd1074e69b6641` 加之前各轮未提交的修改，2026 年 12 月 24 日。只在本地工作树，未提交、未推送。结论见 [README](README.md)。

## 哪些验证过，哪些没有

| 环境 | 做了什么 | 能说明什么 |
|---|---|---|
| Node 模拟 | 真实的 `Index.ets`、`ConnectionController.ets`、卡片代码和 VPN 扩展在一部模拟手机里一起跑：锁屏、界面被冻结、VPN 随后停掉、解锁 | 卡片何时写、写什么 |
| Go 模拟时钟 | 记住的网站何时过期、忘掉；失败的查询留多久 | 规则和时间 |
| Linux 本机回环 | sing-box 对着自建的十种 TCP 节点，数连接和提问；mini-box 对着模拟的隧道口 | 真实连接上的行为 |
| Linux 本机回环，让 Linux 丢掉旧连接的包 | 两个内核对着各种真实节点：节点整个坏掉，或只有旧连接悄悄失效 | 断线多久后被发现、查询多久后得到回答 |
| Linux 真实 TUN | 系统自己的查询经 TUN 进入两个真实内核，途中换网、断网、掐断节点 | 整条数据通路 |
| HarmonyOS 真机 | **没有做** | 卡片的样子、耗电、ArkTS 编译都还不知道 |

本机没有 HarmonyOS SDK，ArkTS **没有编译过**，只经过类型剥离后的运行测试和项目静态检查。

## 失败在前，通过在后

“改前”是这一轮开始时的代码，不是 Git 里的基线。

| 测试 | 改前 | 现在 |
|---|---|---|
| `TestRealTunLookupsOutliveAChangeOfNetworks`（真实 TUN，两个内核） | 换网途中的四步里，sing-box 有三步、mini-box 有三步是 12 个名字全部没查到；sing-box 换网后一页要 13 条连接 | 全部查到，数字见下表 |
| `TestRealTunKnownDomesticSiteNeedsNoNode`（真实 TUN，两个内核） | 每次换网又经节点问一遍；节点坏了或内核重建以后，4 秒内没查到 | 只问国内解析器，1 毫秒内 |
| `TestResolverStaysKnownAsOneThatShares`（sing-box） | 换网或睡醒后，1 个名字 2 条连接、3 次提问，12 个名字 13 条、14 次 | 1 条、1 次；1 条、12 次 |
| `TestLookupsSurviveTheEndOfTheirConnection`（sing-box） | 12 个在途的查询以 `use of closed network connection` 失败 | 全部得到回应 |
| `TestMiniLookupsOutliveTheNetwork`、`TestMiniHoldsFewLookups`（mini-box） | 5 种情形全部没有回应，64 个上限的用例也失败 | 通过 |
| `TestLookupsOfOneSocketDoNotWait`（mini-box 的协议栈） | 第一件没答完，第二件就等不到回答，2 秒后超时 | 通过 |
| `dns_known_sites_test.go`（mini-box） | 能在旧代码上编译的 8 项中 6 项失败，共 22 种情形。通过的 2 项是本来就不该变的行为 | 通过 |
| `TestQuestionIsAnsweredThoughItsQUICSessionIsGivenUp`（锁屏换节点，QUIC 节点） | sing-box 的 4 种组合全部在 10.0 秒时失败，mini-box 的 4 种通过 | 全部通过，回答最迟 8.1 秒 |
| `TestQuestionIsAnsweredThoughItsConnectionIsGivenUp`（锁屏换节点，十种 TCP 节点） | 18 格中 1 格失败：sing-box 加 AnyTLS，3.0 秒时 `use of closed network connection` | 全部通过 |
| `TestLookupOnAQuietLostSession`（AnyTLS，四条备用连接一起失效） | 4 格全部不合格，其中 3 格查不到，1 格要 6 秒。数字见 README | 通过，最迟 3.1 秒 |
| `TestRequestAfterAQuietLostSession`（同上，先来的是网页请求） | 2 格全部失败 | 通过，后来的请求 1 秒内都有回应 |
| [cards_while_hidden.test.mjs](../cards_while_hidden.test.mjs) | 10 项中 8 项失败。通过的 2 项是本来就不该变的行为 | 10 项通过 |

`known_sites_singbox_test.go`、`lookups_held_singbox_test.go` 和几个只测规则的用例用到新代码，在旧代码上无法编译，不能算失败对照。它们由下面的变体守住，整条通路由上面的用例对照。

### 真实 TUN 上的数字

每格依次是：没查到的名字数，连接数和提问数，用时。“一页”是 12 个名字。

| 步骤 | sing-box 改前 | sing-box 现在 | mini-box 改前 | mini-box 现在 |
|---|---|---|---|---|
| 刚连上，查 1 个名字 | 0，2 / 3 | 0，2 / 3 | 0，1 / 1 | 0，1 / 1 |
| 打开一页 | 0，1 / 12 | 0，1 / 12 | 0，0 / 12 | 0，0 / 12 |
| 换网后查 1 个名字 | 0，2 / 3 | 0，1 / 1 | 0，1 / 1 | 0，1 / 1 |
| 换网后打开一页 | 0，13 / 14，20 毫秒 | 0，1 / 12，10 毫秒 | 0，1 / 12，10 毫秒 | 0，1 / 12，10 毫秒 |
| 打开一页的途中换网 | **12**，13 / 14，5 秒 | 0，2 / 24，1.01 秒 | **12**，1 / 12，5 秒 | 0，2 / 24，1.01 秒 |
| 打开一页的途中换了 DNS 服务器 | 0，13 / 14，0.72 秒 | 0，2 / 24，1.01 秒 | 0，2 / 24，1.02 秒 | 0，2 / 24，1.01 秒 |
| 打开一页的途中断网，0.6 秒后来了新网络 | **12**，13 / 14，5 秒 | 0，1 / 24，1.61 秒 | **12**，0 / 12，5 秒 | 0，1 / 24，1.61 秒 |
| 没有网络时打开一页，随后来了网络 | **12**，0 / 0，5 秒 | 0，1 / 12，1.01 秒 | **12**，0 / 0，5 秒 | 0，1 / 12，1.01 秒 |

| 已认出的国内网站 | sing-box 改前 | mini-box 改前 | 两个内核现在 |
|---|---|---|---|
| 第一次 | 3 毫秒 | 4 毫秒 | 2 毫秒 |
| 换到另一个网络 | 又经节点问 3 次 | 又经节点问 1 次 | 不经节点，1 毫秒内 |
| 节点坏了 | 4 秒没查到 | 4 秒没查到 | 1 毫秒内 |
| 内核重建，节点仍是坏的 | 4 秒没查到 | 4 秒没查到 | 1 毫秒内 |

第一次查询时的“3 次提问”里，有 2 次是 sing-box 自己在试解析器，每次启动内核只有一回。

### 以前留下、这一轮才发现的三个问题

前两个的线索是同一条，全套测试里有一格偶尔超时：两个 TUIC 节点之间换备用节点，用了 11.04 秒，上限是 11 秒。起初当作机器太忙，追下去发现是真问题。

- **换备用节点时的计时。** 内核先发现断线，查询换连接重问，3 秒的计时从头开始，决定就晚到 10.5 秒以后，而 sing-box 只给一次查询 10 秒。现在计时接着算。另外，被对方当场切断的查询也会等换节点的结果，不再马上失败。
- **AnyTLS 的备用连接。** 为上一条写用例时，AnyTLS 一格以另一种方式失败。协议库等不到确认时自己在第 3 秒关掉连接，比内核的断线判断早一点点，报的又是普通的“已关闭”，查询因此不再重问。这与换节点无关，平时悄悄断线也会遇到。
- **关连接时的数据竞争。** 竞争检测偶然报出一次，在 mini-box 用的 VMess 库的 `Close` 里。新用例 `TestMiniNodeFlowsMayBeClosedAtAnyTime` 在竞争检测下让它必现：改前 42 种节点配置里 19 种失败，报出 21 处竞争，都在 VMess 和 Shadowsocks 2022 的库里；现在全部通过，没有竞争。另外写了一个小程序，让两个线程紧盯着同一个字段，在本机的 arm64 上确实读到过只写了一半的值，约占 1% 的回合，所以不只是理论。真实使用中，关闭动作只看一次，要正好落在约 10 纳秒里。Vision 的关闭方式和其他协议不同，补了 `TestMiniVisionEndsWithoutAnAlert`：直通以后多发一个 TLS 告警，网站那边会报 `bad record MAC`。
  收尾时的完整复跑又报出一次，这回在默认内核：检查节点的握手被取消时，TLS 会从另一个线程关连接。新用例 `TestChecksAndLookupsMayEndAtAnyTime` 在竞争检测下让它必现：改前 18 格里 2 格失败，是 sing-box 的 VMess 和 Shadowsocks 2022，报出 6 处竞争；现在全部通过，没有竞争。

### 这一轮自己带进来、又修掉的六个问题

| 问题 | 怎么发现的 | 现在 |
|---|---|---|
| 连续三次换网时都有查询在途，sing-box 会认定解析器不能共用连接，之后一分钟每个查询各开一条。8 次换网一共开了 134 条 | 通读代码时怀疑，先写用例看到失败 | 每次不超过 2 条，平均不超过 1.5 条。`TestResolverStaysKnownAfterManyChangesUnderAPage` |
| 换网或睡醒后的一瞬间，新查询可能落到刚关掉的连接上，并让那条连接上所有等着的查询一起失败。手机忙的时候才会碰到 | 全套测试在机器忙时失败了几格。10 个进程同时跑，把它放大 | `TestLookupsSurviveAnEndThatIsNoticedLate` 让它必现：修之前 12 个里丢 9 到 11 个，现在一个不丢 |
| 闲着时关掉的连接，机器忙时晚一步才被察觉，被误算成“途中断开”，于是下次多开一条连接 | 同上 | `TestOnlyBreaksUnderAQuestionCount` |
| 判断“节点是否沉默”时，恰好碰上断线判断自己在复查，会看漏 | 新用例 10 个进程同时跑，20 轮里失败 13 轮 | `TestSpareConnectionsGoWithALostOne` 让它必现 |
| 换备用节点的计时改好以后，旧连接放弃时 TLS 补发的告别包被当成又一次提问。节点本来就可疑时，3 秒后会白白多做一次检查 | 重跑前几轮的变体，有一个以前抓得到的这次没抓到，顺着查出来的 | 连接结束以后写出的东西不再计时。`TestQuestionThatIsAskedAgainKeepsItsTime` 多了“没有人提问”这一种 |
| mini-box 在同一网络上连续更换 DNS 服务器时，会把一个查询重复三次以上 | 旧用例 `TestMiniResetDNSAnswersWaitingClients` 失败，用例没有改 | 仍然最多重复一次。补了 `TestMiniAsksTwiceAtMostOnOneNetwork` |

## 离线检查

| 检查 | 结果 |
|---|---|
| Node 应用层回归 | 136 个文件，1,704 项通过，0 失败，0 跳过 |
| `verify_stage1.py`、`verify_stage2.py` | 通过 |
| 规则包校验 | 通过，版本仍为 `2026.12.18-r3` |
| TypeScript 类型检查 | 改动前后都是 372 条，没有新增。这些来自检查器不认识的系统接口 |
| Go 默认构建 | 142 项，141 通过，1 跳过 |
| Go 精简 sing-box 构建 | 320 项，307 通过，13 跳过 |
| Go 完整 sing-box 构建 | 329 项，317 通过，12 跳过 |
| Go QUIC 构建 | 373 项，358 通过，15 跳过 |
| Go QUIC 构建，开启竞态检查 | 373 项，357 通过，16 跳过，0 处数据竞争 |
| 真实 TUN（Linux） | 12 项通过 |
| mini-box 与 minitun | 通过，都另跑了竞态检查 |
| 原生桥接层两项（退出事件、节点指令） | 通过 |
| 四种构建的 `go vet`，另按 macOS 检查一遍 | 通过 |
| `git diff --check` | 通过 |

跳过的都是要真实 TUN（已另跑）、要手动开启的测量，或供父测试调用的子进程入口。不同构建会重复运行同一批测试，不应相加。

## 故意改坏的变体

共 837 个，每个只改坏一处，**全部被测试发现**。

| 组 | 数量 | 内容 |
|---|---:|---|
| 本轮 | 167 | 怎样记住和忘掉国内网站、换网时留住的查询、解析器连接的共用与关闭、换备用节点的计时、AnyTLS 的备用连接、关连接的方式、锁屏后的卡片 |
| 前几轮 | 670 | 断线恢复、省电、分流、备用节点、内存上限、进程优先级、自动重连、多任务提示各组，按现在的代码更新过写法 |

前几轮的变体里，有一个以前抓得到的这次没抓到，由此查出上面说的“告别包”问题。修好以后，相关的几组又重跑了一遍。

第一遍跑时漏掉的，都补了用例或删掉了多余的判断，再重跑到全部发现。补用例时顺带确认了几处原来没有测到的行为：国内解析器说“没有这个名字”时怎么办、两个网站共用一个地址时以最后问的为准、查询在途时中间还路过几个连不通的网络、AnyTLS 的协议库抢先关掉连接时备用连接怎么办。

## 开销

Linux 本机回环，Trojan 节点，一个加密解析器。字节是节点收发的总和。

| 情形 | 改前 | 现在 |
|---|---|---|
| 刚启动，查 1 个名字 | 14,715 字节，2 条连接 | 14,717 字节，2 条 |
| 换网后查 1 个名字 | 14,725 字节，2 条 | 7,282 字节，1 条 |
| 换网后打开一页（12 个名字） | 94,673 字节，13 条 | 9,458 字节，1 条 |
| 打开一页的途中换网 | 8,207 字节，12 个全部失败 | 10,606 字节，全部查到 |


- 记住一个网站约占一个名字加一个时间，512 个封顶。没有定时器。
- sing-box 留着一个失败的查询，要用一个最长 10 秒的定时器，到点就作罢。没有失败的查询就没有定时器。mini-box 不用定时器。
- 卡片只在界面离开的那一刻多写一次。

### 查过、没有改：QUIC 经 TCP 节点

内核每传 1 MiB 用的 CPU 毫秒数，Linux 本机回环，各测两轮：

| 内核 | 流量 | TCP | QUIC |
|---|---|---|---|
| sing-box | 高速下载 | 4.53 / 4.37 | 4.62 / 4.67 |
| sing-box | 8 Mbit/s 视频 | 34.08 / 31.84 | 34.61 / 33.91 |
| mini-box | 高速下载 | 3.99 / 4.26 | 4.46 / 4.46 |
| mini-box | 8 Mbit/s 视频 | 31.94 / 30.47 | 30.06 / 29.08 |

只含内核的 CPU，不含无线模块，也没有模拟真实丢包。

## 复现命令

在工作树根目录运行：

```sh
node --test tests/stage2/cards_while_hidden.test.mjs
```

对照旧代码，把 `LINKFLOW_ROOT` 指向旧的工作树：

```sh
LINKFLOW_ROOT=/abs/path/old-tree node --test tests/stage2/cards_while_hidden.test.mjs
```

在 `core/mini-box` 下运行，不需要任何标签：

```sh
go test -timeout 2m -run 'Site|Domestic' . ./directdns
```

以下在 `core/linkflow-singbox` 下运行，需要 `singbox` 标签和对应的 `go.mod`，后两条还要 Linux。QUIC 节点的用例另需 `with_quic` 标签，指纹和 Vision 另需 `with_utls`：

```sh
go test -timeout 2m -tags singbox,with_gvisor,with_embedded_certificate ./pkg/minitun
go test -timeout 3m -tags singbox,with_gvisor,with_embedded_certificate -run 'TestSingBox|HeldLookups|FailedLookup|OtherLookups|ResolverStays|LookupsSurvive|LookupsDial|OnlyBreaks|ResolverThatIs|FailedLookupTells|MiniLookups|MiniHolds|MiniAsks' ./pkg/engine
go test -race -timeout 3m -tags singbox,with_gvisor,with_embedded_certificate -run 'FlowsMayBeClosed|ChecksAndLookupsMayEnd' ./pkg/engine
go test -timeout 3m -tags singbox,with_gvisor,with_embedded_certificate -run 'QuestionIsAnswered|QuestionThatIs|QuietLostSession|Spare|LostAnyTLS|PassOverDropped|WhatANodeOwes|WhichLookups|VisionEnds' ./pkg/engine
unshare -Urn go test -timeout 3m -v -tags singbox,with_gvisor,with_embedded_certificate -run 'RealTunLookupsOutlive|RealTunKnownDomestic' ./pkg/engine
```

工作树是浅克隆，`verify_stage2.py` 要借用另一份本地仓库的 Git 对象目录才能比对历史归档，做法见[更早的记录](../2026-12-23-night-retention/Validation.md)。

## 局限

- 节点、解析器和网站都是本机上自建的。换网是向内核发出的通知，不是真的换了网卡。
- 手机上从 Wi-Fi 切到流量要多久、系统何时通知应用，都没有测。超过 10 秒，留着的查询就作罢，和以前一样要应用自己再问。
- 国内网站是否认得出，取决于节点那边的解析器给不给国内地址。给境外地址的（例如网站在境外也有服务器），仍然经过节点，和以前一样。
- 内核启动后的第一个查询，sing-box 仍要多用 1 条连接、2 次提问。
- “悄悄断线”是让 Linux 丢掉旧连接的包。真实的路由器和运营商各有各的做法，没有在手机上试过。
- AnyTLS 的第一条坏连接仍要等满 3 秒才知道（mini-box 查过几次网址后是 1.5 秒）。
- 默认内核里，应用自己的连接仍由 VMess 库关闭，还有上面说的数据竞争。那是上游代码，没有动。粗算每天一万条连接，几十年才会碰上一次崩溃。
- 节点那一侧连续三次弄断正在用的解析器连接时，sing-box 仍会有一分钟不共用连接。这是它自己的规则，没有动。
- mini-box 的协议栈恰好在换掉的瞬间收到一个查询，代码有处理，没有用例能稳定重现。
- 卡片没有在手机上渲染过，三种语言的文字长度只在代码里核对过。
- CPU 时间和字节数来自 Linux，不能换算成手机耗电。
