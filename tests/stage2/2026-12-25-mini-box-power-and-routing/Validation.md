# 验证记录 · MINI-BOX 的省电和智能分流

> **12 月 26 日复核**　下文记录当时的实验版本。[合并复测](../2026-12-26-mini-box-regression/README.md)已撤回 VLESS REALITY 写端关闭后固定 5 秒回收的策略。UDP/443 仅在当前流识别出 QUIC Initial 时采用 30 秒空闲期限。下文的无线唤醒次数来自特定场景的估算，未计入应用层定时查询。

基线 `04c4c0adcd382abe0c005e61bbbd1074e69b6641` 加之前各轮未提交的修改，2026 年 12 月 25 日。这一轮提交为 `076a917`，之后与 GitHub 上的 `618d469` 合并。结论见 [README](README.md)。

只改了 Go 代码，而且只有 mini-box 用到的部分。sing-box、ArkTS 代码、权限和设置都没有动，默认内核仍是 sing-box。

## 哪些验证过，哪些没有

| 环境 | 做了什么 | 能说明什么 |
|---|---|---|
| Go 模拟时钟 | 分流的判断、等多久、记多久，连接留多久，Hysteria2 和 TUIC 多久说一次、断网时怎样 | 规则和时间 |
| 本机回环，真实的 mini-box | 锁屏、解锁、断线、手机深睡以后恢复，八种节点加 Hysteria2 和 TUIC | 哪些包会发，哪些不会，断了的连接何时发现 |
| Linux 真实 TUN，三方对比 | 改前的 mini-box、sing-box、现在的 mini-box 同时锁屏 30 分钟，Trojan 和 Hysteria2 节点各一次 | 信号被叫醒几次。不能换算成手机耗电 |
| 公共 DNS 的真实回答 | 约 1,900 个公开的网站名，在电脑上直接查询，存下 89 个当测试数据 | 判断的规则对真实网站准不准 |
| HarmonyOS 真机 | **没有做** | 耗电、分流和消息是否及时都还不知道 |

## 怎样认出绕路的国内网站

860 个公开的国内网站名里，150 个（17%）不在任何名单上。从国外看，它们的 126 个网址像国外网站，其中 45 个在国内也有服务器。以前这 45 个全部走节点，用同样设置的 sing-box 也一样。

另查了约 1,070 个国外公司、新闻网站和国内公司海外版的网址，看会不会认错。规则先用脚本在这些真实回答上试，没有把国外公司的网站认成国内的。最难分的和认得出的一共 89 个存下来，由真实的内核回放。

判断分两步，两步都要通过：

1. 问节点那边的解析服务器：国内的访客会得到什么地址。必须全部是国内地址。
2. 网站在国外的地址要经过名单上的国内加速服务，或者它的域名由名单上的国内服务器管理。

只做第一步会把谷歌、苹果等在国内有服务器的网站也算进来，所以第二步不能省。

| 存下的样本 | 数量 | sing-box 直连 | mini-box 改前直连 | mini-box 现在直连 |
|---|---:|---:|---:|---:|
| 国内网站，国内也有服务器 | 45 | 0 | 0 | 39 |
| 国外公司的网站 | 14 | 0 | 0 | 0 |
| 海外版、新闻等其他网站 | 30 | 2 | 0 | 2 |

- 没认出的 6 个是 `mobvista.com`、`ones.ai`、`seebug.org`、`www.didiglobal.com`、`www.mobvista.com`、`www.seebug.org`。它们用自己的域名服务器，名单上没有，看不出属于国内公司。
- 最后一行，mini-box 直连的 2 个是央视国际台的 `news.cgtn.com` 和 `www.cgtn.com`，本来就是国内网站。sing-box 直连的 2 个是 `voovmeeting.com` 和它的 `www`，那是腾讯会议的海外版，应当走节点。mini-box 把三个这样的海外版固定走节点。当时这条规则排在国内地址名单之后，`voovmeeting.com` 查网址走节点，连接仍会直接出去。后来已修正，见[四个内核对比](../2026-12-25-four-cores/Validation.md)。
- sing-box 的数字用的是应用给它的真实设置和应用自带的名单，在草稿里跑的，没有放进测试。

多问一句的代价：80 个国外网站里，第二个回答比第一个晚的中间值是 0 毫秒，九成不超过 2 毫秒，最多 147 毫秒。没上名单的国内网站，九成不超过 161 毫秒，最多 383 毫秒。每个网站大约一天一次，最多等 400 毫秒，超过就照旧走节点。

## 锁屏 30 分钟

6 个应用各开一条连接等消息，期间来 5 条消息，做 3 次后台请求（查一个新网址，再取一次数据）。三方各在自己的网络里，同时跑。包到过以后按 10 秒算信号还开着。

| | mini-box 改前 | sing-box | mini-box 现在 |
|---|---:|---:|---:|
| 信号被叫醒 | 29 次 | 31 次 | 8 次 |
| 其中没人需要的 | 21 次 | 23 次 | 0 次 |
| 信号开着 | 333 秒 | 323 秒 | 86 秒 |
| 发出的包 | 107 | 118 | 94 |
| 收到的包 | 83 | 91 | 68 |
| 流量 | 51.1 KB | 59.6 KB | 50.5 KB |

没人需要的那些，是每条安静的连接各自每 5 分钟问一次“还在不在”，以及请求过后 10 秒或 20 秒才来关的连接。

### 节点是 Hysteria2 或 TUIC

节点换成 Hysteria2 再量 30 分钟，内容相同，也是三方同时跑。服务器自己不定时发包：

| | mini-box 改前 | sing-box | mini-box 现在 |
|---|---:|---:|---:|
| 信号被叫醒 | 117 次 | 119 次 | 72 次 |
| 其中没人需要的 | 111 次 | 112 次 | 68 次 |
| 信号开着 | 1,212 秒 | 1,208 秒 | 753 秒 |
| 发出的包 | 168 | 160 | 173 |
| 收到的包 | 155 | 156 | 114 |
| 流量 | 42.0 KB | 46.8 KB | 42.6 KB |

这次用的是测量程序的一个改版，留在草稿里，没有放进测试。

这两种协议只要还有一条连接开着，就得定时说一声“我还在”。服务器通常等 30 秒，等不到就把所有连接一起丢掉。用到的库最迟 15 秒就说一次，不能再晚。现在由 mini-box 自己来说：亮屏时照旧 15 秒，锁屏时 25 秒，服务器等得更短时跟着缩短。

- 服务器肯等更久时也不超过 25 秒。[QUIC 的标准](https://www.rfc-editor.org/rfc/rfc9000#section-10.1.2)说，路上的网络设备大多 30 秒不见包就忘掉连接。
- Hysteria2 说的是一条没有内容的流，[HTTP/3 的标准](https://www.rfc-editor.org/rfc/rfc9114#section-6.2.3)专门留了这种类型，服务器必须忽略。TUIC 说的是它自己的心跳包。
- 没有回应就每秒再说一次，直到服务器等满 30 秒，然后停下。以前由库来重发，间隔越来越长。
- 解锁时，安静了超过 15 秒的连接马上说一次，断没断立刻知道。

**代价是信号断得久一点时，连接更容易断。** 用模拟时钟让信号在各个时刻消失，数有多少次连接保不住：

| 信号消失 | 改前 | 现在 |
|---|---:|---:|
| 5 秒以内 | 0 | 0 |
| 10 秒 | 0 | 约五分之一 |
| 15 秒 | 约三分之一 | 约五分之二 |
| 20 秒 | 约三分之二 | 约三分之二 |

断过一次，或者发现手机深睡过，一小时内就改回 15 秒。

**服务器如果是 sing-box 搭的，这一项省不下来。** 它的 Hysteria2 和 TUIC 服务器默认每 10 秒自己来问一次，手机拦不住，用哪个内核都一样。先前用这种服务器量过 30 分钟，间隔设成 15 秒，mini-box 120 次，sing-box 119 次。

官方的服务器没有实测，只看了公开的源码和说明，2026 年 12 月 25 日：

- [Hysteria2](https://github.com/apernet/hysteria/blob/master/core/server/config.go) 默认等 30 秒，自己不来问，遇到没有内容的流直接忽略。和上面表里的情形一样。
- [TUIC](https://docs.rs/crate/tuic-server/latest/source/README.md) 默认只等 10 秒，手机每 5 秒就得说一次，改前改后都一样，信号没有机会休息。

### 证书

加密证书只收一次，在公开的服务器上量过：连 `8.8.8.8:853`，第一次收 5,690 字节，以后 1,291 字节。`www.debian.org` 从 6,203 降到 1,317，`www.python.org` 从 6,148 降到 1,516。`letsencrypt.org` 和 `go.dev` 不支持，每次照旧完整地收，没有坏处。

## 失败在前，通过在后

“改前”是这一轮开始时的代码，不是 Git 里的基线。

| 测试 | 改前 | 现在 |
|---|---|---|
| `TestLockedPhoneSendsNothingByItself`（7 条安静的连接，锁屏） | 每条自己发了 2 至 3 个包 | 一个都不发 |
| `TestSilentConnectionsAreAskedRarely`（有别的包收发时） | 安静的连接没人问 | 只问安静了 5 分钟的，每条一次，刚用过的不问 |
| `TestLostConnectionsAreFoundInCompany`（6 条连接断了，应用在等消息） | 5 秒内都没发现 | 来消息、解锁或应用自己发心跳时，都能发现。没有网络时不会错杀 |
| `TestLockedMiniClosesWhatNobodyUses`（8 种节点） | 3 秒后还留着 1 至 3 条没人用的连接 | 全部收掉，在用的一条不动 |
| `TestLockedMiniLetsTheQUICSessionGo`（Hysteria2、TUIC） | 锁屏后还留着一条，继续发包 | 收掉，之后一个包都不发 |
| `TestWhatShowsThatTheRadioIsOn` | 没有这个判断 | 收发了数据才算，空的不算 |
| `TestLockedQUICSpeaksOnlyWhenItMust`（Hysteria2、TUIC，模拟时钟，锁屏 8 小时） | 1,912 次 | 1,152 次，连接始终是同一条。服务器只等 20、10 或 6 秒时跟着缩短 |
| `TestMiniNodesSendTheirCertificatesOnce`（Trojan、VMess、VLESS、AnyTLS） | 每次重新收 | 第二次起不再收。模仿浏览器的连接保持原样 |
| `TestLaterConnectionsTakeUpTheSession` | 每次收 1,782 字节 | 少收 300 字节以上。测试用的证书很短，真实的见上 |
| `TestSessionDoesNotReplaceTheCertificate` | 没有可接着用的 | 证书过期或不再受信任，接着用时也会拒绝 |
| `TestMiniVLESSRealityConnectionEndsSoonAfterItsApplication` | 8 秒后还没结束，原来是 30 秒 | 5 秒 |
| `TestDatagramFlowLastsWhileItIsUsed`、`TestQUICFlowIsRecalled` | 安静的 QUIC 通路 60 秒才收 | 30 秒，再用时网站名还在 |
| `TestRealSitesSeenFromHome`（上面的样本） | 45 个里认出 0 个 | 39 个，国外网站没有认错 |
| `TestOverseasEditionsStayOnTheNode` | 没有这条保护 | 三个海外版固定走节点，用户自己的规则优先 |

`mini-box/dns_from_home_test.go`、`dns_idle_test.go`、`dnswire/ask_test.go` 和 `directdns/sites_abroad_test.go` 用到新函数，在旧代码上无法编译，不能算失败对照。它们由下面的变体守住。

## 速度、内存和 CPU 有没有变差

和上一次一样的三方对比，三方紧挨着轮流跑，次序每轮不同，共六轮，取中间值。现在和改前的每一项都在波动范围以内，省电没有拿速度去换。

| 情形 | 量的是 | mini-box 改前 | sing-box | mini-box 现在 |
|---|---|---:|---:|---:|
| 一个接一个的请求 | 每个的 CPU，毫秒 | 0.56 | 0.73 | 0.57 |
|  | 每个唤醒线程 | 19.9 | 23.8 | 20.0 |
|  | 400 个以后，内存 MiB | 9.84 | 14.3 | 9.87 |
| 来回的短消息 | 每个唤醒线程 | 6.68 | 7.76 | 6.73 |
| 一页 40 个请求 | 整页，毫秒 | 14.4 | 133 | 14.5 |
|  | 整页的 CPU，毫秒 | 32.9 | 66.7 | 33.5 |
| 下载 | 1 个同时，MiB/s | 643 | 538 | 640 |
|  | 6 个同时，MiB/s | 651 | 663 | 653 |
|  | 1 个同时，每 MiB 的 CPU，毫秒 | 2.27 | 3.53 | 2.29 |
| 40 Mbit/s 的下载 | 每 MiB 的 CPU，毫秒 | 14.5 | 21.6 | 14.5 |
|  | 每 MiB 唤醒线程 | 379 | 918 | 377 |
| 8 Mbit/s 的视频 | 每 MiB 的 CPU，毫秒 | 17.6 | 31.4 | 17.7 |
|  | 每 MiB 唤醒线程 | 294 | 694 | 296 |
| 上传 | 1 个同时，MiB/s | 538 | 733 | 540 |
|  | 6 个同时，MiB/s | 763 | 718 | 700 |
| 数据报 | 1 条：每秒来回 | 140,573 | 119,655 | 140,532 |
| 查网址 | 新名字，毫秒 | 0.10 | 0.10 | 0.11 |
| 安静的连接 | 200 条，内存 MiB | 16.9 | 24.4 | 16.8 |
|  | 200 条，锁屏以后，内存 MiB | 13.3 | 21.9 | 13.3 |
| 节点不收 | 12 个上传卡住，内存 MiB | 10.1 | 24.3 | 10.2 |
| 大文件中的小请求 | 二十个里最慢的，毫秒 | 1.67 | 2.67 | 1.67 |
| 同时打开很多 | 500 条里能用的 | 500 | 500 | 500 |
| 换网时开着的连接 | 多久知道，毫秒 | 0.13 | 0.12 | 0.12 |
| 锁屏 | 开着 50 条，8 秒内唤醒 | 0 | 0 | 0 |

- 一次只传一个文件时，sing-box 的上传仍然快三成多。540 MiB/s 远高于手机网络，原因见[上一次的说明](../2026-12-25-mini-box-forwarding/README.md)。
- “6 个上传”三方每轮都有波动，改前 729 至 780，现在 656 至 773。
- sing-box 的“一页 40 个请求”有一轮出现了连接超时，那一轮没有计入。
- 对比之后又改了 Hysteria2 和 TUIC 的连接多久说一次，没有再比。对比用的节点不是这两种，改动也不碰数据收发。
- 对比用的是全局代理模式，所以“查网址”不含多问的那一句。它的代价见上面分流一节。

## 离线检查

| 检查 | 结果 |
|---|---|
| Go 默认构建 | 147 项，146 通过，1 跳过 |
| Go 精简 sing-box 构建 | 348 项，328 通过，20 跳过 |
| Go 完整 sing-box 构建 | 359 项，340 通过，19 跳过 |
| Go QUIC 构建 | 417 项，395 通过，22 跳过 |
| Go QUIC 构建，开启竞态检查 | 417 项，394 通过，23 跳过，0 处数据竞争 |
| 真实 TUN（Linux） | 17 项全部通过，10 个进程同时再跑一遍，170 次全部通过 |
| mini-box 与 minitun | 通过，都另跑了竞态检查 |
| 本轮的用例，10 个进程同时跑 | Hysteria2 和 TUIC 的 200 遍全部通过。锁屏和分流的 20 遍，有 2 个进程跑到最后一项时到了时限，是时限设得太紧，那一项另补 30 遍，全部通过 |
| 四种构建的 `go vet`，另按 macOS 检查一遍 | 通过 |
| Node 应用层回归 | 137 个文件，2,048 项通过，0 失败，0 跳过 |
| `verify_stage1.py`、`verify_stage2.py` | 通过 |
| 规则包校验 | 通过，版本仍为 `2026.12.18-r3` |
| TypeScript 类型检查 | 和上一轮相同，没有改 ArkTS 代码 |
| 原生桥接层两项（退出事件、节点指令） | 通过 |
| `git diff --check` | 通过 |

跳过的都是要真实 TUN（已另跑）、要手动开启的测量，或供父测试调用的子进程入口。不同构建会重复运行同一批测试，不应相加。

### 复跑时没通过的

下面几次查到底都是测试自己的问题，产品代码没有因此改动，断言也没有放宽。

- `TestMiniRequeryRejectsInconsistentExit`：现在会在同一条连接上同时问两个问题。测试里的假解析服务器答完一个就不再读，也不关连接，每 100 次约有 2 次把另一个问题卡住 5 秒。真实的服务器会把同一条连接上的问题都读完，假的也改成这样。改后普通构建 1,000 次、竞态检测 300 次全部通过。
- `TestRestartedMiniBoxKnowsTheNames`、`TestTunnelNamesNoAddressItDoesNotCarry` 和 Trojan 的几项：节点会随握手发来下次接着用的凭据，而 Go 的内存管道没有缓冲，两头互相等。换成真实的本机连接。
- `TestMiniNodesSendTheirCertificatesOnce` 里的 AnyTLS：假节点关得太早，偶尔赶在客户端写完之前。改成等客户端写完再关。
- `TestRealTunKnownDomesticSiteNeedsNoNode` 的 sing-box 一半：换网以后 sing-box 会多问两次，机器忙时晚到，被算进了下一步。改成等它问完。这是以前就有的，十个进程同时跑时碰到一次。
- `TestHeldDownloadIsBounded`：竞态检测下机器慢，数据还没开始到就量了。改成先等它开始。
- `TestDownloadSetsNoAlarmForEachBurst`：数的是整个进程的闹钟。同一进程连跑 8 遍以上时，前面的测试一分钟后留下的闹钟会混进来，这一轮之前的代码也一样。改成在单独的进程里数，60 遍每次都是 3 个。

## 改动的文件

产品代码，都在 `core` 下：

| 文件 | 内容 |
|---|---|
| `mini-box/dns_from_home.go`（新） | 替“国内的访客”问一次，再看网站属于谁 |
| `mini-box/dnswire/ask.go`（新） | 写出这种问题，读懂回答里的别名和域名归属 |
| `mini-box/dns.go`、`dnswire/ipv4only.go` | 没上名单的网站按新办法判断 |
| `mini-box/directdns/sites.go`、`directdns.go` | 记住不是国内的网站，一天，最多 1,024 个，只存摘要 |
| `mini-box/dns_share.go`、`dnswire/stream.go`、`engine.go` | 去解析服务器的连接留多久可以调，证书只收一次 |
| `mini-box/trojan/trojan.go` | 证书只收一次 |
| `linkflow-singbox/pkg/engine/mini_sleep_singbox.go`（新） | 锁屏时什么时候问、什么时候收，解锁时怎样恢复 |
| `linkflow-singbox/pkg/engine/tcp_line.go`、`tcp_info_singbox.go`、`tcp_info_none_singbox.go` | 锁屏时系统不再替安静的连接定时发包 |
| `linkflow-singbox/pkg/engine/mini_anytls.go` | 没人用的连接留多久可以调 |
| `linkflow-singbox/pkg/engine/mini_quic.go`、`mini_quic_singbox.go` | 同上，另外 Hysteria2 和 TUIC 由 mini-box 自己说“我还在”，锁屏时说得更晚 |
| `linkflow-singbox/go.singbox.mod` | 写明直接用到的 `quic-go`，版本和 sing-box 自己用的相同，没有新的下载 |
| `linkflow-singbox/pkg/engine/mini_anytls_singbox.go`、`mini_vmess_singbox.go` | 证书只收一次 |
| `linkflow-singbox/pkg/engine/mini_vless_singbox.go`、`mini_tail.go` | REALITY 连接在应用关掉以后 5 秒结束 |
| `linkflow-singbox/pkg/engine/backend_mini.go` | 接上以上各项，固定的公共地址段和三个海外版 |
| `linkflow-singbox/pkg/minitun/relay.go`、`forward.go` | QUIC 通路 30 秒 |

另外在 `docs/privacy-policy-draft.md` 里加了一句，写明智能分流多问的那一句用的是大家都一样的公共地址段。

新的测试文件：

| 文件 | 内容 |
|---|---|
| `mini-box/dns_from_home_test.go`、`dnswire/ask_test.go`、`directdns/sites_abroad_test.go` | 分流的判断、超时、换网、同时很多个 |
| `engine/mini_home_view_test.go`、`engine/testdata/home_sites.json` | 89 个真实网站，用应用自带的名单 |
| `engine/mini_sleep_linux_test.go`、`mini_sleep_test.go`、`mini_sleep_quic_linux_test.go` | 锁屏和解锁 |
| `engine/mini_quic_keepalive_test.go` | Hysteria2 和 TUIC 锁屏时多久说一次，丢包、断网、深睡、改时间以后怎样 |
| `engine/mini_tls_sessions_test.go`、`mini-box/trojan/session_test.go`、`mini-box/dns_idle_test.go` | 证书只收一次，连接留多久 |
| `engine/mini_vless_reality_tail_test.go` | REALITY 连接的结束 |
| `engine/core_radio_linux_test.go` | 锁屏 30 分钟的测量，平时跳过 |

行为是有意改变的，所以改过断言的旧测试只有这几处：

- `TestServiceRecordOfAKnownDomesticSite`、`TestKnownDomesticSiteThatIsRefused`：已知的国内网站，浏览器另问的“服务记录”不再退回去问节点。节点那边给的可能是国外服务器的密钥，在国内用不了。没有这条记录，浏览器照常打开。
- `TestRealTunKnownDomesticSiteNeedsNoNode`：mini-box 第一次遇到新网站时问两句，以前是一句。
- `TestMiniRoutedConfigFollowsThePlan`：多了一条固定的规则，就是那三个海外版。
- `TestDatagramFlowLastsWhileItIsUsed`、`TestQUICFlowIsRecalled`：QUIC 的时限从 60 秒改为 30 秒。
- `TestMiniQUICKeepsAnOpenFlowAlive`：以前数发了几个包，现在数信号被叫醒几次，另外限制每次最多 3 个包。间隔的要求没有变。Hysteria2 每次多一个回执，和前面的包在同一次里。

## 故意改坏的变体

共 396 个，每个只改坏一处，**全部被测试发现**。

| 组 | 数量 | 内容 |
|---|---:|---|
| 本轮，分流 | 52 | 两步判断、等多久、记多久、换网、同时很多个，写出和读懂 DNS |
| 本轮，省电 | 77 | 锁屏时发不发包、问谁、什么时候问，没人用的连接留多久，证书只收一次，Hysteria2 和 TUIC 什么时候说、说什么 |
| 上一次重写转发层时的 | 116 | 全部重跑 |
| 更早几轮碰到这些文件的 | 151 | 断线恢复、解析服务器共用连接、国内网站的记忆、备用节点 |

本轮的第一遍漏掉 11 个，另有 8 个改法编译不过，当时不算数。漏掉的里面有 1 个说明那段代码多余，删掉了，其余补了用例。编译不过的改好以后又漏了 1 个：国内网站的 IPv6 地址可能在国外，这时应当只把 IPv6 留在节点上，不影响网站其余部分。补了 `TestForeignIPv6AddressAtHome`，再跑到全部发现。

后来加的 Hysteria2 和 TUIC 那 29 个，第一遍漏掉 5 个：1 个说明那段等待多余，删掉了，其余补了用例。这次改到的文件，以前的变体也重跑了一遍，连同这 29 个共 82 个，全部被发现。

更早几轮有 4 种写法在改动以后对不上了，已按同样的意思搬到新代码上。

## 想过，没有做

| 做法 | 为什么不做 |
|---|---|
| 锁屏时继续用过期的查询结果 | 可能连到已经搬走的服务器 |
| Hysteria2、TUIC 锁屏时干脆断开所有连接 | 能省很多电，但消息要等应用重连才到，应当由用户决定 |
| 提前备好一条到节点的连接 | 打开网页会快一些，但多花流量和电，也要由用户决定 |
| 替国外网站也查一次国内解析服务器 | 能多认出几个，但会把国外网站的名字告诉国内 |

## 和 mihomo、Xray

后来的实测见[四个内核对比](../2026-12-25-four-cores/README.md)。下面是这一轮当时从公开文档看到的，2026 年 12 月 25 日：

| | 安静的连接默认多久发一次包 | 没上名单的网站 |
|---|---|---|
| mini-box，锁屏时 | 不自己发 | 先问节点那边，认出是国内的才告诉国内解析服务器 |
| sing-box | 5 分钟，之后每 75 秒，从源码看到 | 先问节点那边，地址是国内的才直连 |
| [mihomo](https://wiki.metacubex.one/en/config/general/) | 15 秒。安卓上默认关掉 | [文档里的写法](https://wiki.metacubex.one/en/config/dns/)是先问 `nameserver`，国内地址直接采用，否则用 `fallback` |
| [Xray](https://xtls.github.io/en/config/transports/sockopt.html) | 45 秒 | 按设置里的次序问，没有默认的国内国外判断 |

mihomo 那种写法把 `nameserver` 设成国内服务器，也能认出这 45 个网站，代价是没见过的名字全都告诉了国内。

## 复现命令

在 `core/mini-box` 下运行，不需要任何标签：

```sh
go test -timeout 2m ./...
```

以下在 `core/linkflow-singbox` 下运行，需要对应的 `go.mod`，最后一条还要 Linux：

```sh
go test -timeout 5m -tags singbox,with_gvisor,with_embedded_certificate,with_utls,with_quic -run 'Locked|QUIC|HTTP3|SilentConnections|LostConnectionsAre|WhatShows|CertificatesOnce|EndsSoon|RealSites|Overseas' ./pkg/engine
LINKFLOW_RADIO=30 unshare -Urn go test -timeout 80m -v -tags singbox,with_gvisor,with_embedded_certificate,with_utls,with_quic -run LockedRadio ./pkg/engine
```

最后一条是锁屏 30 分钟的对比，每个内核 30 分钟，不设 `LINKFLOW_RADIO` 就跳过。

## 局限

- 节点和网站都是本机自建的，没有真实的无线模块。10 秒是常见的 4G 数值，5G 和 Wi-Fi 不同。
- 电脑一直醒着，相当于手机因为别的事没有深睡。手机深睡时，两个内核的定时器都停着，省下的会少一些。
- 有的网络几分钟不见包就忘掉连接。锁屏时如果长时间一个包都没有，断掉的连接要等应用自己的心跳或者解锁才会发现。
- 服务器自己发来的“还在不在”，手机这边拦不住。
- 库没有公开服务器肯等多久，mini-box 按名字去读它内部的数值。以后换了版本、名字变了，就自动退回由库每 15 秒说一次，`TestQUICPatienceIsKnown` 会报错提醒。
- 网站的归属会变。样本是 2026 年 12 月 25 日的回答，之后会有出入。认错时的后果是一个国内公司的网站直连，不会把国外公司的网站送去直连。
- 多问的那一句依赖节点那边的解析服务器支持替别处的访客回答。应用固定用的 `8.8.8.8` 支持；不支持时和以前一样走节点。
