# MINI-BOX 分流数据包测试的 DNS 替身修复

2026-12-26 本地复测。仅改动 `core/linkflow-singbox/pkg/minitun/smart_path_test.go`。测试文件原始字节与 `cf5ece5` 一致。[修复补丁](fix.patch)已从同一文件独立重放并逐字节核对。

## 复现和原因

初次整包竞态测试在 `named-transport-opaque` 场景报告收尾时仍有一个活动连接。单独重复四个场景各 100 次，400 次中复现 5 次，其中命名国内场景 1 次、命名服务场景 2 次、不透明传输场景 2 次。5 次都显示累计打开 4 条流、剩余 1 条活动流、共享 DNS 1 条、待拨号 0 条。

- 测试里的模拟解析器要求上游请求与客户端的事务 ID 完全一致。共享解析器会为每个请求分配 ID，再在应答时恢复客户端 ID。模拟端拒绝正常的上游请求，迫使两次共享重试后再走单次解析。
- 模拟端应答后关闭管道。引擎异步回收共享 DNS 套接字，测试却在关闭客户端协议栈后立即要求引擎活动流为零。两个独立生命周期的先后顺序造成间歇失败。

## 修正和结果

模拟端校验帧长度与 ID 以外的所有请求字节，按实际收到的 ID 应答。客户端完整 DNS 应答校验保留，包含恢复后的原始 ID。原有的出口、目标、协议、载荷、重复拨号和最终零残留断言全部保留。在清理解析连接前新增断言，要求只拨过一条解析连接和一条客户端连接，所有业务流已释放，待拨号与重复业务拨号都为零。随后用引擎的 `ResetDNS` 收回测试解析连接，核对原有零残留断言。没有新增等待或延长超时。

[脱敏结果](results.csv)按叶用例统计。修正后用 `-race` 将四个场景各重复 500 次，2,000 次全部通过。再跑一次完整 `pkg/minitun` 竞态测试，141 个叶用例全部通过，无跳过。两组用例有重叠。使用本地 Go 1.26.12、macOS ARM64、项目现有 gVisor 竞态适配和依赖。业务及模拟解析器均为进程内管道。结果只能说明修复了测试替身与收尾判断，不能据此认定真机断联原因或功耗改善。

在项目原有带 `singbox` 标签的测试环境中，进入 `core/linkflow-singbox`，使用原有的主机依赖及竞态适配。分别在改前、改后执行对应次数，最后整包复测。

```sh
go test -tags singbox,with_gvisor,with_quic,with_utls,with_embedded_certificate -race -run '^TestSmartRoutePacketPath$' -count=100 ./pkg/minitun
go test -tags singbox,with_gvisor,with_quic,with_utls,with_embedded_certificate -race -run '^TestSmartRoutePacketPath$' -count=500 ./pkg/minitun
go test -tags singbox,with_gvisor,with_quic,with_utls,with_embedded_certificate -race -count=1 ./pkg/minitun
```
