# 验证记录 · MINI-BOX 的转发层

基线 `04c4c0adcd382abe0c005e61bbbd1074e69b6641` 加之前各轮未提交的修改，2026 年 12 月 25 日。只在本地工作树，未提交、未推送。结论见 [README](README.md)。

只改了 Go 代码。除了一处两个内核共用的小毛病（见“最后一遍查出的旧毛病”），都在 mini-box 用到的部分。ArkTS 代码、权限和设置都没有动，默认内核仍是 sing-box。

## 哪些验证过，哪些没有

| 环境 | 做了什么 | 能说明什么 |
|---|---|---|
| 两个协议栈对接 | 一个当手机，另一个是被测的转发层，中间的每个包都看得到，也能故意丢掉 | 连接怎样结束，占多少内存，丢包以后怎样 |
| Go 模拟时钟 | 半边结束的连接、沉默的数据报各留多久 | 规则和时间 |
| Linux 真实 TUN | Linux 自己的应用经 TUN 进入真实的 mini-box，途中换网、断网、停 VPN | 应用何时得到通知，新连接多久能用 |
| Linux 真实 TUN，三方对比 | 改前的 mini-box、sing-box、现在的 mini-box 轮流跑同样的流量，内核单独一个进程 | 只有三者的差别有意义，绝对数字不能换算到手机 |
| HarmonyOS 真机 | **没有做** | 手机上的速度、耗电、断线提示都还不知道 |

## 失败在前，通过在后

“改前”是这一轮开始时的代码，不是 Git 里的基线。

| 测试 | 改前 | 现在 |
|---|---|---|
| `TestRealTunWaitingApplicationsHearAtOnce`（真实 TUN：换网、断网、停 VPN） | 三种情形下，应用等满 2 秒都没有得到通知 | 2 毫秒内全部知道 |
| `TestRealTunNewConnectionRightAfterTheChange`（真实 TUN：断线后马上重连） | 原来的应用一直不知道断线，还在等 | 应用马上知道。之后十个新连接里最慢的约 1 毫秒能用，十个进程同时跑时最慢一次 89 毫秒 |
| `TestRealTunConnectionOpenedWithoutANetwork`（真实 TUN） | 网络回来后还要等 630 毫秒左右，五条都一样 | 300 毫秒的上限内 |
| `TestRealTunManyConnections`（真实 TUN） | 600 条连接里 344 条不能用 | 全部能用 |
| `TestRealTunCollectsSeldomWhileTheScreenIsOn`（真实 TUN：亮屏时连续 100 个请求） | 回收内存 23 次，省电模式下 15 次 | 4 次，省电模式下 3 次 |
| `TestMiniHoldsFewOpenings`（没有网络时留着的首包） | 一个都没留 | 留最后 64 个，每条连接只留一个 |
| `TestManyConnectionsAtOnce` | 700 条连接里 444 条不能用 | 全部能用 |
| `TestLookupsLeaveRoomForConnections`、`TestDatagramsLeaveRoomForConnections` | 1,500 件查询从第 258 件起没有回答；数据报占满名额后，新连接被拒绝 | 各自计数，互不影响 |
| `TestStuckUploadIsBounded`（节点不收） | 替应用收下 524 KB | 192 KB 的上限内 |
| `TestHeldDownloadIsBounded`（应用不读） | 替应用取来 1,040 KB | 256 KB 的上限内，含手机系统自己收下的 64 KB |
| `TestTransferThatStopsIsBounded`（传得很快时忽然停住） | 上传时替应用收下约 700 KB，下载时取来约 3 MB | 256 KB 的上限内 |
| `TestQuietConnectionsHoldLittle` | 每条安静的连接占 93 KB，连同手机那一头 | 33 至 35 KB |
| `TestQuietDatagramFlowsHoldLittle` | 每条安静的通路占 88 KB，连同手机那一头 | 26 至 35 KB |
| `TestSlowKernelLosesNoPacket`（系统收得慢） | 2,000 个数据报只到了 257 个 | 一个不丢 |
| `TestDownloadSetsNoAlarmForEachBurst` | 200 阵数据设了约 200 次闹钟 | 200 阵数据只设 3 次闹钟 |
| `TestWaitingApplicationsHearThatTheirConnectionsAreGone` | 40 个应用全部还在等 | 全部知道 |
| `TestHowAConnectionEnds`、`TestUnreachableSiteIsNoEmptyReply` | 半路断开、网络没了、网站连不上，应用看到的都是正常结束 | 看到的是出错 |
| `TestLongReplyAfterTheRequestIsNotCut` | 40 秒时被切断 | 不切断 |
| `TestPortIsFreeAgainAfterTheEnd` | 重用同一个端口，5 秒内连不上 | 马上连上 |
| `TestLongAnswerComesOverTCP`、`TestLongDatagramComesThroughInPieces`、`TestLongerPacketThanConfigured`、`TestDatagramsOfEveryLengthComeThrough`、`TestDatagramThatIsTooLongIsLostWhole` | 超过一个包的数据报被丢掉；太长的 DNS 回答照样整个发出，不说明还有更多，应用改用 TCP 问又被拒绝 | 通过 |
| `TestFailedLookupOverTCPIsToldAtOnce`、`TestRefusedDatagramsAreToldAtOnce` | 用 TCP 查网址一律被拒绝；规则挡下的数据报没有回音，应用干等到超时 | 马上知道 |
| `TestGoodbyeIsNoQuestion`（两个内核共用：关掉去解析服务器的旧连接） | 服务器一听到“再见”就挂断，被记成节点一次没有回答 | 不记。真的提问被挂断，照样记 |

另有六个用例在旧代码上也通过：`TestApplicationThatIsGoneHoldsNothing`、`TestDownloadIsCutIntoPackets`、`TestLostLastPacketIsSentAgain`、`TestSlowApplicationGetsTheWholeReply`、`TestMiniBlockedWriterHoldsNothingUpForLong`、`TestMiniPacketsWhileTheNetworkComesAndGoes`。它们守的是本来就对、重写时不能弄坏的行为。

用到新函数的几个用例（例如 `TestOpenings`、`TestNoRoomForMore`、`TestMiniPacketForAStackThatHasEnded`）在旧代码上无法编译，不能算失败对照。它们由下面的变体守住。

## 改前、sing-box 和现在

每一格是三轮的中间值。同一项由三方紧挨着跑，次序每轮不同；锁屏一项三方同时跑。内核单独一个进程，内存是它的匿名内存，CPU 和唤醒次数也只算它，写明“连同应用和节点”的除外。

“来回的短消息”用的 CPU，三轮之间就能差一倍，所以另让三方同时跑了八轮：改前 0.15、sing-box 0.15、现在 0.12 毫秒，每个来回唤醒线程 8.1、8.1、6.5 次。

| 情形 | 量的是 | mini-box 改前 | sing-box | mini-box 现在 |
|---|---|---:|---:|---:|
| 启动 | 刚启动，内存 MiB | 5.05 | 4.62 | 5.12 |
|  | 第一个请求，毫秒 | 7.24 | 8.32 | 3.68 |
|  | 第一次查网址，毫秒 | 3.33 | 4.08 | 2.26 |
|  | 停止，毫秒 | 1.04 | 1.33 | 1.30 |
|  | 再启动，毫秒 | 3.53 | 2.85 | 3.22 |
| 一个接一个的请求 | 每个，毫秒 | 0.66 | 0.68 | 0.63 |
|  | 二十个里最慢的，毫秒 | 0.88 | 0.99 | 0.76 |
|  | 每个的 CPU，毫秒 | 0.63 | 0.73 | 0.57 |
|  | 每个唤醒线程 | 21.2 | 23.2 | 19.7 |
|  | 400 个以后，内存 MiB | 23.7 | 14.2 | 9.86 |
| 来回的短消息 | 来回，毫秒 | 0.12 | 0.18 | 0.17 |
|  | 每个的 CPU，毫秒 | 0.11 | 0.19 | 0.16 |
|  | 每个唤醒线程 | 7.29 | 7.92 | 6.61 |
| 锁屏 | 开着 50 条，8 秒内的 CPU，毫秒 | 0 | 0 | 0 |
|  | 开着 50 条，8 秒内唤醒 | 0 | 0 | 0 |
| 一页 40 个请求 | 整页，毫秒 | 421 | 217 | 14.2 |
|  | 整页的 CPU，毫秒 | 79.7 | 63.2 | 32.5 |
| 下载 | 1 个同时，MiB/s | 581 | 525 | 635 |
|  | 1 个同时，每 MiB 的 CPU，毫秒 | 3.76 | 3.58 | 2.26 |
|  | 1 个同时，同上，连同应用和节点 | 4.85 | 4.68 | 3.25 |
|  | 6 个同时，MiB/s | 47.1 | 18.4 | 656 |
|  | 6 个同时，每 MiB 的 CPU，毫秒 | 5 | 4.15 | 2.60 |
|  | 6 个同时，同上，连同应用和节点 | 6.42 | 5.41 | 3.74 |
| 40 Mbit/s 的下载 | 每 MiB 的 CPU，毫秒 | 20.1 | 22.1 | 14.4 |
|  | 同上，连同应用和节点 | 32.6 | 36.1 | 29.1 |
|  | 每 MiB 唤醒线程 | 903 | 927 | 380 |
| 上传 | 1 个同时，MiB/s | 767 | 727 | 535 |
|  | 1 个同时，每 MiB 的 CPU，毫秒 | 2.59 | 2.67 | 2.85 |
|  | 6 个同时，MiB/s | 721 | 651 | 710 |
|  | 6 个同时，每 MiB 的 CPU，毫秒 | 2.68 | 2.80 | 2.63 |
| 8 Mbit/s 的视频 | 每 MiB 的 CPU，毫秒 | 30.5 | 30.8 | 17.3 |
|  | 同上，连同应用和节点 | 38.2 | 38.8 | 25.4 |
|  | 每 MiB 唤醒线程 | 693 | 694 | 302 |
| 数据报 | 1 条：每秒来回 | 115,710 | 120,928 | 143,285 |
|  | 1 条：丢失，% | 0 | 0 | 0 |
|  | 1 条：每 1,000 个的 CPU，毫秒 | 12.0 | 10.4 | 8.58 |
|  | 8 条：每秒来回 | 162,758 | 166,567 | 202,268 |
|  | 8 条：丢失，% | 0 | 0 | 0 |
|  | 8 条：每 1,000 个的 CPU，毫秒 | 12.3 | 11.6 | 8.60 |
| 查网址 | 新名字，毫秒 | 0.12 | 0.10 | 0.10 |
|  | 每个的 CPU，毫秒 | 0.08 | 0.07 | 0.06 |
|  | 查过的名字，毫秒 | 0.10 | 0.04 | 0.05 |
| 安静的连接 | 没有连接，内存 MiB | 8.45 | 7.48 | 7.99 |
|  | 50 条，内存 MiB | 10.9 | 11.3 | 11.5 |
|  | 200 条，内存 MiB | 22.8 | 24.2 | 16.2 |
|  | 200 条，锁屏以后，内存 MiB | 19.9 | 21.8 | 13.2 |
| 应用不读 | 之前，内存 MiB | 9.17 | 7.63 | 7.77 |
|  | 12 个下载停着，内存 MiB | 22.4 | 11.2 | 11.2 |
|  | 12 个下载停着，锁屏以后，内存 MiB | 20.3 | 9.50 | 9.25 |
| 节点不收 | 之前，内存 MiB | 8.77 | 7.60 | 8.15 |
|  | 12 个上传卡住，内存 MiB | 57.3 | 23.9 | 9.92 |
| 大文件中的小请求 | 小请求，毫秒 | 1.59 | 1.47 | 0.96 |
|  | 二十个里最慢的，毫秒 | 4.19 | 2.98 | 1.63 |
| 同时打开很多 | 250 条里能用的 | 250 | 250 | 250 |
|  | 500 条里能用的 | 255 | 500 | 500 |
| 换网 | 换网本身，毫秒 | 0.12 | 0.07 | 0.11 |
|  | 之后第一个请求，毫秒 | 0.84 | 0.91 | 0.66 |
| 换网时开着的连接 | 多久知道，毫秒 | 5,006 | 0.11 | 0.13 |
| 安静的数据报通路 | 没有通路，内存 MiB | 8.35 | 7.52 | 8.16 |
|  | 100 条，内存 MiB | 12.6 | 12.3 | 11.8 |
| 少见的包（1 为通过） | 1,372 字节的数据报 | 1 | 1 | 1 |
|  | 3,000 字节的数据报，分片 | 0 | 1 | 1 |
|  | 用 TCP 查网址 | 0 | 1 | 1 |
|  | ping | 0 | 1 | 0 |
| 网站先说话 | 问候语，毫秒 | 0.61 | 0.63 | 0.59 |

### 这一轮自己带进来、又修掉的问题

| 问题 | 怎么发现的 | 现在 |
|---|---|---|
| 内核真正用着的内存平时只有 1.5 MiB 了，而 Go 默认比这多用一半就回收一次。于是每 100 个小请求要回收 39 次，改前连续 400 个请求平均是 9 次，每个请求的 CPU 因此比改前多三成到五成 | 三方对比里这一项比改前差。让三方同时跑确认以后，用性能剖析找到原因 | 亮屏时两次回收之间至少隔 4 MiB，100 个请求回收 3 至 4 次，每个请求的 CPU 和改前持平。锁屏时照旧收紧。`TestRealTunCollectsSeldomWhileTheScreenIsOn`、`TestPaceFollowsTheHeap` |
| 数据报通路的名额从和连接合用的 256 条提高到 1,024 条，每条却仍捏着 64 KB 的缓冲区。点对点应用一多，最坏要占改前的四倍内存 | 定稿以后再通读一遍，按最坏情形算出来的 | 缓冲区 16 KB，最多 512 条，合计是改前上限的一半。`TestQuietDatagramFlowsHoldLittle` |
| 断网的一瞬间，读包的线程手里正好有一个包，而协议栈刚刚关掉。新代码把它当成隧道坏了，整个 VPN 会话随之结束，包里的查询也丢了。改前的代码没有这个毛病 | 通读新代码时怀疑。窗口只有几纳秒，靠碰运气碰不到，所以把这一步拆成单独的函数，按固定顺序跑，两种失败都看到了 | 包交给下一个协议栈，没有就先留着。`TestMiniPacketForAStackThatHasEnded` |

复跑时还有几次没通过。下面这些查到底都是测试自己的问题，产品代码没有因此改动，断言也没有放宽到会漏掉错误。只有最后一次不是，见下一节。

- 竞态检测在 `TestChangesAreLimited` 里报过 2 处，在 `TestPaceGoesWithTheScreen` 里报过 1 处，都是测试的记录列表没有加锁；在 `TestSpareConnectionsGoWithALostOne` 和 `TestAnotherAddressIsNoProof` 里报过 3 处，是测试自建的节点收尾时没有等监听线程结束。节点的那段和 `TestChangesAreLimited` 是以前的测试代码。
- `TestMiniPacketForAStackThatHasEnded` 数的是提问次数，机器忙时数不准。改成等应用真正收到回答。
- `TestMiniBlockedWriterHoldsNothingUpForLong` 给收尾留的时间太紧，从 1.2 秒放宽到 5 秒。它要抓的错误是永远不结束。
- `TestPortIsFreeAgainAfterTheEnd` 只等手机那一头的旧连接消失，没有等隧道这一头。竞态检测让程序慢了几十倍，240 次里有 72 次撞上中间这一瞬，新连接被拒绝；正常构建 900 次一次都没有。手机系统一般也不会在这一瞬间重用同一个端口。现在两头都等，竞态检测下 160 次全部通过。
- 三方对比里“锁屏”一项起初时有时无地多出 3 至 5 次唤醒，两个内核都有。查到是 Linux 自己在测试网卡上发 IPv6 路由探询。关掉以后两个内核都是 0 次。
- 四个量内存和闹钟的用例（`TestTransferThatStopsIsBounded`、`TestQuietConnectionsHoldLittle`、`TestQuietDatagramFlowsHoldLittle`、`TestDownloadSetsNoAlarmForEachBurst`）在竞态检测下跳过：那时协议栈的空闲线程一直空转，量出来的数没有意义。它们在正常构建里每次都跑。

### 最后一遍查出的旧毛病

最后一遍真实 TUN，17 项里有 1 项没过：`TestRealTunBackupTakesOverWhileLocked` 的 sing-box 一半。刚换到新网络，还什么都没问过，节点就已经被记了一次“没有回答”。

原因在判断节点好坏的代码里。它是[锁屏时换备用节点](../2026-12-23-locked-failover/README.md)那一轮写的，两个内核共用。关掉去解析服务器的旧连接时，TLS 会先说一声“再见”，服务器一听到就挂断。如果它赶在这边关完之前，代码就把“再见”当成了一次没有回答的提问。没过的那次，前后只差 39 微秒。真实网络里，服务器的挂断要走一个来回，几乎赶不上。就算记了一次，也要连续三次、前后至少 15 秒才会考虑换节点，任何一次成功都会清零。

现在按长度认出“再见”，不当成提问：用现在通行的加密方式，“再见”最长 31 字节，最短的提问是 40 字节。`TestGoodbyeIsNoQuestion` 让服务器每次都赶在前面，TLS 1.2 和 1.3 各试一遍：改前都会误记，现在都不记，真的提问被挂断照样记。以前的用例没有改断言，只把假的提问从几个字节改成和真的差不多长。

## 离线检查

| 检查 | 结果 |
|---|---|
| Go 默认构建 | 147 项，146 通过，1 跳过 |
| Go 精简 sing-box 构建 | 336 项，317 通过，19 跳过 |
| Go 完整 sing-box 构建 | 345 项，327 通过，18 跳过 |
| Go QUIC 构建 | 389 项，368 通过，21 跳过 |
| Go QUIC 构建，开启竞态检查 | 389 项，367 通过，22 跳过，0 处数据竞争 |
| 真实 TUN（Linux） | 17 项全部通过，最后连跑两遍 |
| mini-box 与 minitun | 通过，都另跑了竞态检查 |
| 本轮的用例，10 个进程同时跑 | 引擎 400 次、真实 TUN 50 次、转发层 700 次，“再见”的用例 2,000 次，之前没过的 `TestRealTunBackupTakesOverWhileLocked` 30 次，全部通过 |
| 四种构建的 `go vet`，另按 macOS 检查一遍 | 通过 |
| Node 应用层回归 | 137 个文件，2,007 项通过，0 失败，0 跳过 |
| `verify_stage1.py`、`verify_stage2.py` | 通过 |
| 规则包校验 | 通过，版本仍为 `2026.12.18-r3` |
| TypeScript 类型检查 | 和上一轮相同，没有改 ArkTS 代码 |
| 原生桥接层两项（退出事件、节点指令） | 通过 |
| `git diff --check` | 通过 |

跳过的都是要真实 TUN（已另跑）、要手动开启的测量，或供父测试调用的子进程入口。不同构建会重复运行同一批测试，不应相加。

## 改动的文件

产品代码，都在 `core` 下：

| 文件 | 内容 |
|---|---|
| `linkflow-singbox/pkg/minitun/wire.go`（新） | 网卡接口：直接写隧道，切包 |
| `linkflow-singbox/pkg/minitun/relay.go`（新） | 一条连接、一条数据报通路怎样搬数据，怎样结束 |
| `linkflow-singbox/pkg/minitun/stack.go`、`forward.go`、`lookups.go`、`recall.go` | 上限、缓冲区、结束前先告诉应用、查询不再占协议栈的连接 |
| `linkflow-singbox/pkg/engine/backend_mini.go`、`mini_failed_lookups.go` | 换网和停止的次序，没有网络时留着的首包 |
| `linkflow-singbox/pkg/engine/collector_pace.go`（新）、`traffic_wake.go` | 亮屏时两次回收内存之间至少隔 4 MiB，只对 mini-box 有效 |
| `linkflow-singbox/pkg/engine/node_failover.go` | 去解析服务器的连接说“再见”，不再当成没有回答的提问。两个内核共用 |
| `mini-box/dnswire/fit.go`（新） | 太长的 DNS 回答裁到一个包，并告诉应用改用 TCP |

新的测试文件：

| 文件 | 内容 |
|---|---|
| `minitun/phone_test.go` | 用另一个协议栈当手机，和被测的转发层对接 |
| `minitun/bounds_test.go`、`endings_test.go`、`odd_packets_test.go` | 数量和内存的上限，每一种结束方式，少见的包 |
| `engine/mini_applications_linux_test.go` | 真实 TUN：换网、断网、停 VPN 时应用看到什么 |
| `engine/pace_test.go` | 回收内存的节奏：跟着实际占用变，锁屏时收紧 |
| `engine/core_duel_linux_test.go` | 两个内核的对比，平时跳过 |
| `mini-box/dnswire/fit_test.go` | 太长的 DNS 回答 |

行为是有意改变的，所以改过断言的旧测试只有这几处：

- `TestRefuseTCPDNSAndClosePendingHandshake` 改名为 `TestClosePendingHandshake`。以前 mini-box 拒绝用 TCP 查网址，现在会回答，由新的 `TestLongAnswerComesOverTCP` 检查。
- `TestLookupsOfOneSocketAreBounded` 改名为 `TestLookupsAreBounded`。以前每个套接字最多 16 件，多出的排队；现在一共 1,024 件，再多的由应用自己重问。
- `TestFlowLimitAndPendingDialShutdown` 和 `TestClosePendingDNS` 改看新的计数，连接、数据报和查询分开算。
- `TestMiniTCPReplyDrain` 的 `deadline_error` 一项。节点的连接不支持设时限时，以前当场断开，现在一样留 30 秒。

## 故意改坏的变体

共 188 个，每个只改坏一处，**全部被测试发现**。

| 组 | 数量 | 内容 |
|---|---:|---|
| 本轮，转发层 | 72 | 数量和内存的上限、切包和校验、每一种结束方式、数据报、查询、留着的首包 |
| 本轮，mini-box 引擎 | 17 | 换网、断网、停 VPN 的先后次序，写不出去的隧道，留着的包 |
| 本轮，回收内存的节奏 | 18 | 隔多少再回收，什么时候放宽，锁屏和会话结束以后恢复原样 |
| 本轮，太长的 DNS 回答 | 6 | 裁到多长，怎样告诉应用改用 TCP |
| 本轮，备用节点的判断 | 3 | “再见”不算提问，短的提问照算，连接结束以后写的不算 |
| 前几轮碰到这些文件的 | 72 | 断线恢复、备用节点（49 个，这一处改完以后全部重跑）、查询重问、内存上限 |

前几轮针对旧查询代码的 14 种写法，在重写以后对不上了，已按同样的意思搬到新代码上，算在“转发层”里。

第一遍漏掉 23 个。其中 4 个说明那段代码多余或已经过时，删掉或改了它；1 个只影响快慢，改由三方对比去看；其余补了用例，再跑到全部发现。搬旧写法时查出一处过时的判断：协议栈换掉的一刻，刚到的查询结果会被丢掉重问。现在直接交给应用。

最后一遍又漏了一个以前抓得到的：“关闭时不等任何人”。原来守着它的用例关掉一千条通路后马上去数，靠的是总有几条没收完；上限降到 512 条以后，有时就都收完了。补了 `TestCloseWaitsForEveryone`，让节点放手慢半拍，之后三次都抓到。

加上备用节点的 3 个时也漏过一个：“连接结束以后写的也算提问”。原来的用例写的是一句很短的“再见”，现在按长度就认出来了，守不住这个条件。改成写一段和提问一样长的以后，又抓到了。

## 试过，没有采用

都在 Linux 本机上，每组的几种做法同时跑。

| 做法 | 结果 | 为什么不用 |
|---|---|---|
| 发给应用的包先攒一下再写 | 每 MiB 唤醒 337 次变成 437 次 | 更差 |
| 读节点的数据前先等 2 至 5 毫秒 | 没有变化 | 没有收益 |
| 只让内核用一个处理器核 | 每 MiB 的 CPU 从 4.21 降到 3.31 毫秒 | 高速传输也只剩一个核，风险不值得 |
| 每段数据只交接一次 | CPU 省 7%，唤醒省 4% | 省得少，代码复杂很多 |
| 隧道的 MTU 从 1,400 提高到 9,000 | 下载 595 变成 893 MiB/s，上传 490 变成 995 MiB/s，每 MiB 的 CPU 省四到六成 | 不知道 HarmonyOS 接不接受。值得在真机上单独试一次 |

## 复现命令

在 `core/mini-box` 下运行，不需要任何标签：

```sh
go test -timeout 2m ./dnswire
```

以下在 `core/linkflow-singbox` 下运行，需要 `singbox` 标签和对应的 `go.mod`，后两条还要 Linux：

```sh
go test -timeout 2m -tags singbox,with_gvisor,with_embedded_certificate ./pkg/minitun
go test -timeout 3m -tags singbox,with_gvisor,with_embedded_certificate -run 'TestGoodbye|TestPace|TestMini(Backend|Packet|Holds|Asks|Lookups|Blocked|Pace)' ./pkg/engine
unshare -Urn go test -timeout 3m -v -tags singbox,with_gvisor,with_embedded_certificate -run 'TestRealTun(Waiting|NewConn|Connection|Many|Collects)' ./pkg/engine
LINKFLOW_DUEL=3 unshare -Urn go test -timeout 30m -v -tags singbox,with_gvisor,with_embedded_certificate -run 'TestCoreDuel$' ./pkg/engine
```

最后一条是两个内核的对比，不设 `LINKFLOW_DUEL` 就跳过，平时跑测试不会碰到。只跑一部分用 `LINKFLOW_DUEL_ONLY`，例如 `LINKFLOW_DUEL_ONLY=download`。

## 局限

- 节点和网站都是本机自建的，没有真实的延迟、限速和无线模块。
- CPU 和唤醒次数来自一台 Linux 虚拟机。同一个程序隔一会儿再跑，能差两三倍，所以三方是轮流跑的，只能比相互的差别，不能换算成手机耗电。
- 换网是向内核发出的通知，不是真的换了网卡。
- HarmonyOS 的系统收到“连接已断”和“没有人接收”这两种通知以后，会不会像 Linux 一样马上告诉应用，没有测过。
- 系统多久重发一次连不上的第一个包，HarmonyOS 上不知道。这里用的是较新的 Linux，头几次每秒一次；旧一些的是 1、3、7、15 秒，在那上面改后的好处更大。
- mini-box 给每个目的地址单独一条数据报通路，有些语音通话要靠一条通路对多个地址才能直连，这种情形没有改善。
- 超过 16 KB 的数据报会整个丢掉，不会只传一截。互联网上见不到这么长的。
- 半边已经结束、另一边 30 秒没有数据的连接，仍然会被收掉。
