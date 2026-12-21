# 12 月 22 日双内核锁屏复测

**短时锁屏未复现上次的退出。** 同一手机、同一节点、仅华为浏览器。sing-box 到第 300 秒、mini-box 到第 248 秒都可查到原 VPN 进程和隧道。sing-box 唤醒后的新请求成功。mini-box 唤醒联网、整夜保活和拔电对照仍需验证。

[真机报告](Report.md) · [源码补丁](mini-single-packet.patch) · [验证记录](Validation.md) · [上轮故障](../2026-12-21-dual-core/Report.md) · [华为工单技术要点](../2026-12-21-dual-core/Huawei-notes.md)

## 95 条脱敏记录

| 数据 | 条数 | 如何解读 |
| --- | ---: | --- |
| [浏览器](browser.csv) | 16 | 8 次随机请求与 8 次正文核对，包括一次准备阶段重跑 |
| [后台与锁屏](background.csv) | 34 | 12 个亮屏点、18 个休眠点、4 个开始和结束标记 |
| [资源与设置](resources.csv) | 32 | 安装、内核回执、FD、断开和恢复核对 |
| [系统](system.csv) | 13 | 接口、路由、扩展和界面状态 |
| 合计 | 95 | 按 seq 关联，连续无重复 |

在此目录运行 `shasum -a 256 -c SHA256SUMS` 和 `python3 -B check_compare.py`。[复算脚本](check_compare.py)不需要设备、节点或网络。原始快照可能过期，请结合 fresh_30s 和 snapshotAgeSec 阅读 FD。

## 本次交付

- [mini-box 写包处理](../../../core/linkflow-singbox/pkg/engine/backend_mini.go)和[完整回归用例](../../../core/linkflow-singbox/pkg/engine/mini_emit_repro_test.go)已经纳入同一次提交。单个包超出可接受大小时丢弃该包，保留原有会话和其他连接。该错误与上轮退出之间尚无因果证据。[定向分析](Analysis.md)包含修复前后对照。
- [离线双内核实验](offline/README.md)、[低功耗计时器](lowpower/README.md)和[提前降档的反例](idle-delay-evidence/README.md)提供复算脚本与数据。复现旧实验需使用 c886b0e 的独立检出。未合入提前降档试验。
- [清单](SHA256SUMS)覆盖本目录全部交付文件，清单自身除外。没有上传签名、安装包、用户配置、页面正文、设备标识或原始日志。
