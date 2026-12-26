### MINI-BOX 的 CIDR 分流查找

仅对已有的不重叠前缀索引增加起点表。512 到 65,535 条时，按 IPv4 / IPv6 和首字节定位起点，表内容为 513 个 uint16（1,026 字节）。首地址在前一个区间的宽前缀仍作为候选，最终由 Contains 判断。更小或更大的不重叠表用全范围二分。重叠表保持原有按掩码和声明顺序匹配。未增加查询、定时器、缓存、锁或保活流量。

在 macOS arm64、Go 1.26.12、GOMAXPROCS=5 上，以同一套测试代码分别编译上版 policy.go 与本次版本，按 AB、BA、AB、BA、AB 交替运行，每版每组 5 次。regional.csv 列出每次 ns/op 及中位数。规则取应用自带 cn_ip.json（4,106 个 IPv4 和 1,346 个 IPv6 前缀）。每组循环使用固定种子的 4,096 项地址表。hit 均从包内采样，mixed 隔项改为按种子生成的地址，可能仍在包内。host 为附加未命中域名的 IPv4 混合查询。只计查找，不计编译或真实网络请求。所有场景两版均为零堆分配。结果受主机负载和 CPU 频率影响，不能直接换算为电池、网页加载或吞吐改善。

在完整仓库 core/mini-box 目录执行。比较旧版时在隔离副本内保留相同 regional_ip_test.go，替换为上一版 policy.go。每版分别执行下列基准命令五次并交替顺序。

```sh
export GOMAXPROCS=5 GOWORK=off GOPROXY=off
go test -count=1 -v ./policy
go test -race -count=1 ./policy
go vet ./policy
go test -run '^$' -bench '^BenchmarkRegionalIP$' -benchmem -benchtime=180ms -count=1 ./policy
```

新版本 991,160 次分流动作、出口标签、回退标记与原全表二分一致。独立构造 511、512、65,535、65,536 条表验证跨桶、IPv4 映射、IPv6 末地址、域名与端口优先级。独立模块若没有应用规则包，真实规则测试会跳过，需要在完整仓库中复现。
