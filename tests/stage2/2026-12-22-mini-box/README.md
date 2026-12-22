# mini-box 智能分流、DNS 回收与读取重试

2026 年 12 月 22 日 · 主机离线验证 · 早晨双内核真机复测之后

[验证报告](Validation.md) · [完整源码补丁](mini-box-next.patch) · [复现方法](replay/README.md) · [修复前后对照](replay/comparison.csv) · [读取重试数据](replay/readloop.csv) · [文件校验](SHA256SUMS)

这四项变更已纳入本次提交。默认内核仍为 sing-box。没有新增权限、后台心跳或定时网络请求。**本次没有操作手机。** [早晨的 95 条记录](../2026-12-22-dual-core/README.md)来自修改之前的版本。

| 变更 | 已验证的行为 | 代码与回归 |
| --- | --- | --- |
| 共享地址上的出口选择 | 无域名的 TCP、UDP 请求选择最近仍有效的出口。不会借另一出口的较长有效期延长自己的绑定 | [路由](../../../core/mini-box/route.go) · [用例](../../../core/mini-box/route_lease_test.go) |
| 共享地址统计 | 主出口先到、指定出口后到时，也能记下这两个出口共用地址。两种顺序均回归 | [DNS 应答处理](../../../core/mini-box/dns.go) · [顺序复现](replay/exit_aging_offline_test.go) |
| 同网 DNS 重置 | 取消旧解析器的拨号，释放已经建立的解析连接。保留同目标和同端口的普通业务连接 | [引擎](../../../core/mini-box/engine.go) · [用例](../../../core/mini-box/dns_reset_bypass_test.go) |
| TUN 临时读错退避 | 连续临时错误按 10、20、40、80 毫秒等待，之后上限 80 毫秒。成功读取后恢复初始等待。停止可打断等待 | [读取循环](../../../core/linkflow-singbox/pkg/engine/backend_mini.go) · [用例](../../../core/linkflow-singbox/pkg/engine/mini_read_retry_test.go) |

## 使用补丁

[基线 d0c04ce](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/d0c04ce2f523c7194a97e11c485606e3f9b71bea) 的 Git 树为 `3149be48f680172c9115f37fae4596d1e777d127`。补丁覆盖 4 个实现文件和 3 个测试文件。本次已更新的 develop 直接使用源码即可。仅在需要重建旧版对照时，将补丁保存在独立检出目录外，再在干净的基线根目录执行以下命令。

```sh
git apply --index --check /path/to/mini-box-next.patch
git apply --index /path/to/mini-box-next.patch
git write-tree
```

只应用补丁所得目录树为 `3faa7d2be33ff7ebf2ba7cf2eb6e141f6796e4aa`。包含本目录和根 README 更新的完整提交有另一目录树标识。

## 待真机验证

保持相同的节点、浏览器范围和规则。两核交换顺序，比较切网后的首请求、锁屏期间进程和隧道、解锁后首次新响应、正常断开后的 FD 回落。若设备允许，补充长锁屏以及关闭 VPN、sing-box、mini-box 的同机拔电对照。观察到隧道仍在不能单独证明业务可用。
