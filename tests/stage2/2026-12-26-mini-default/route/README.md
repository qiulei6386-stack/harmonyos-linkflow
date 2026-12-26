# MINI-BOX 单地址 DNS 应答与智能分流

2026 年 12 月 26 日，基于 develop 的 `67a5d893da3d13e6ab85f56ced91adacb71bb5f7`。本轮只测离线合成报文，不涉及真实节点或手机。基线已含 ECH 防误直连修复。

## 发现与改动

单条 A 或 AAAA 应答原先也要把地址写入临时映射表，再遍历、查询规则、取出，有时还要从表中删除。在预检中，智能规则单条 A 应答结算约 191 ns，跳过地址处理的全局模式约 59 ns。两种策略承担的工作不同，预检只用于定位开销。

- 原报文解析器遇到唯一合法 IN A 或 AAAA 时，直接把地址与 TTL 交给同一个分类函数。在可能直连或有指定出口的情况下，仍按需写入强制保护表。多条记录、HTTPS 和 SVCB 地址提示仍合并重复地址并保留最长 TTL。
- 只在没有公网 IP 直连规则、没有次级出口且有直连域名例外时，省去无意义的 IP 规则查找，继续记录 ECH 保护。非公网地址、IPv4 限制和端口相关规则沿用原处理。
- 缓存命中没有延长保护期限时，省去锁内一次重复写入。锁顺序、整批容量检查、世代与取消检查、时钟读取位置、到期判定均未改变。没有新增长驻地址表、后台任务或查询。

## 同机交替测量

Go 1.26.12，darwin/arm64，每次单核，8 组相邻对照，奇数轮先基线，偶数轮先候选。表中两列耗时取各组中位数，变化取每轮候选相对同轮基线的百分比变化中位数。百分比按每对先行保留三位小数计算。负值表示耗时降低。

| 场景 | 基线 ns/次 | 候选 ns/次 | 配对变化 | 候选更快 |
| --- | ---: | ---: | ---: | ---: |
| 智能规则单地址 smart | 174.20 | 96.78 | −42.73% | 8/8 |
| 仅域名直连例外 exception | 161.40 | 81.365 | −48.87% | 8/8 |
| 智能规则缓存命中 cached | 203.60 | 120.25 | −39.92% | 8/8 |
| 预热 4096 地址后更新 pressure | 208.85 | 135.60 | −34.88% | 8/8 |
| 需强制保护的地址 mandatory | 210.85 | 181.45 | −12.97% | 8/8 |
| 四条混合地址 mixed | 469.15 | 448.80 | −5.19% | 6/8 |
| 全局代理 global | 52.685 | 49.57 | −1.58% | 4/8 |
| ECH 域名判断 ech | 114.05 | 108.25 | −5.35% | 6/8 |
| 普通域名判断 plain | 32.635 | 35.11 | +2.59% | 3/8 |

[72 行配对结果](benchmark.csv)。缓存命中每次仍分配一次 48 字节的应答副本。其余场景各轮报告 0 B/op、0 allocs/op，取整后的平均值不代表初始分配或常驻内存。普通域名判断未改代码，观察到轻微变慢。单条地址路径的收益可重复，普通域名、混合地址和全局模式没有稳定改善证据。此处未测实际联网耗时、锁竞争时长、TLS 尾延迟、真机电耗或锁屏稳定性。

## 验证

[竞态记录](checks.csv)的顶层计数与含子测试计数分列。各组有重叠。两版各与原映射表分类模型对照 2640 个合成输入，涵盖主次出口、IPv4 限制、IPv6 映射、拒绝、端口、服务地址提示、重复与异常记录。模型复用当前解析器，只核对分类，并辅以固定预期值测试。新回归测试比较单条记录与两条同址不同 TTL 的结果，检查到期前 1 纳秒与到期时刻。专项 20 轮、相关回归和根包检查均通过。根包排除了两个本机监听用例。

## 复核

两份独立基线副本分别应用 [仅测试补丁](reproduce.patch) 和 [完整补丁](fix.patch)，不可叠加。已验证两份补丁可从基线重放。进入各副本的 `core/mini-box` 目录执行。比较时可先用 `go test -c` 编译各自的测试程序，交替传入下列基准选项对应的 `-test.` 参数。仅测试补丁在旧版也应通过，用于比较性能并确认语义一致。

```sh
export GOPROXY=off GOSUMDB=off GOWORK=off
go test -run '^$' -bench '^BenchmarkOuter(Guard|Settlement)$' -benchmem -benchtime=100ms -cpu=1 -count=1 .
export GOMAXPROCS=4
go test -race -count=20 -run '^TestOuter' .
go test -race -count=1 -run '^Test(NameThatMayStandForAnother|SmartRouting|AddressFromAServiceRecord|ServiceRecordOfA|RouteGuard|ExitAffinity|TheNextEngine|Shared|Requery|CacheHit|AddrRoutes|Outer|DefaultProxy|Address|APrimary|AnswerAddrs|RepeatedResolutions|ConcurrentResolutions|ALateAnswer|StoredAnswers|RepeatedNetwork)' .
go test -race -count=1 -skip '^Test(RealLoopback|ResolverSendsItsCertificatesOnce)$' .
```

分类对照另用 [参考测试](reference_test.go)，本轮使用 Go overlay 加载，也可以将它临时复制到独立副本的同一包中，运行 `go test -race -count=1 -run '^TestRouteClassifyAgainstMap$' -v .`。交付件只包含统计、代码和合成用例。
