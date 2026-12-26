# MINI-BOX 分流、保活与竞态复测

2026 年 12 月 26 日 · LinkFlow Beta 2 · 本轮在开发机运行，未重新安装或测量手机

**建议兼容配置小范围试用，保留 sing-box 为默认内核。** 分流和空闲连接的处理都有改进。当前证据无法确认鸿蒙锁屏一整夜后仍能自动收发，也无法给出比默认内核省多少电的百分比。

[源码提交](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/6cbde1a20bacad1a0d417432d554d1dbbe461e78) · [完整累计补丁](LinkFlow-618d469.patch) · [单独下载复核修复](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/6cbde1a20bacad1a0d417432d554d1dbbe461e78.patch) · [验证数据](summary.json) · [补丁核验脚本](verify.py)

## 适合哪些配置

应用按具体配置核验 Trojan、VLESS（含受支持的 REALITY 组合）、Shadowsocks、VMess、Hysteria2、TUIC 和 AnyTLS。主节点、备用节点和分流出口都要兼容。一个分流方案最多使用 8 个额外指定出口，这个限制不涉及订阅中可保存的节点总数。遇到不兼容时可手动切回 sing-box。参见[应用兼容性检查](../../../app/entry/src/main/ets/core/ProfileConfigManager.ets)和[内核配置解析](../../../core/linkflow-singbox/pkg/engine/mini_select.go)。

## 本次修复与实测

| 场景 | 改动及验证 |
|---|---|
| 海外版网站用了国内 IP | 原来域名与 IP 同时参与判断时，海外版可能被判为直连。保留上游已修正的优先顺序，用 VooV Meeting 验证 TCP、UDP 443 和用户指定的直连例外。 |
| 从节点解析到国内网站 | 额外的地区查询只在自动分流且有专用国内域名规则集时启用。用户临时直连例外不充当网站归属依据。对别名、地址混杂、HTTPS 和 SVCB 提示中的地址逐项判断。应用隐私说明与文档标注了固定的地区查询前缀及用途。 |
| 国内样本的海外回答仅有回环地址 | 首轮普通和竞态测试均复现，新增的 11 个国内样本只认出 10 个。修复后，只有单条无别名的 A 记录 `127.0.0.1` 且原规则允许本地直连时，才可继续核对地区与归属。还须有独立证据，并取得合规的直连答案。没有给站点加白名单。覆盖缺少证明、代理、阻断、混合、别名、其他回环地址及正例。 |
| 解析服务主动收掉复用连接 | 保留上游对多次应答后重建连接的修复。模拟每 25 次回答关闭连接，400 次查询共用 16 条连接。 |
| UDP/443 晚回包 | 当前流确认是 QUIC Initial 才用 30 秒空闲回收。普通流保留 60 秒，复用端口或只记得旧域名不会缩短期限。测试包含第 40 秒回包与 QUIC 回收后再建流。 |
| VLESS REALITY 已结束上传，仍在等待下载 | 撤回一律在安静 5 秒后关闭的做法，遵守调用方设置的读取期限。测试确认等待满 6 秒后才按调用方期限超时。保留慢响应的代价是部分空闲连接可能存活更久。 |

### 智能分流的证据

[站点回放与规则测试](../../../core/linkflow-singbox/pkg/engine/mini_home_view_test.go)连续跑了 5 轮。两份 DNS 快照包含 101 个不重复域名。测试核对向哪方解析、返回的地址以及每个返回地址的 TCP/443 规则选择，未直接访问这些网站。5 轮使用相同样本。

| 标签 | 样本数 | 直连 | 经节点 |
|---|---:|---:|---:|
| 国内 | 56 | 50 | 6 |
| 海外 | 15 | 0 | 15 |
| 其他 | 30 | 2 | 28 |

其中较早的 45 个未列名国内网站识别出 39 个，新增样本为 11/11。6 个未能确认归属的国内域名仍绕行节点。其他类中两个直连样本是 CGTN 域名。样本是有意选择的边界情况，不宜换算为全网准确率。12 月 25 日的[四内核对照](../2026-12-25-four-cores/Validation.md)报告了 773 个计分样本，国内 301 个中 7 个绕行，海外及海外版 472 个中 0 个误直连。该组更大的实验本轮未重跑，两组不能相加。

### 省电和锁屏恢复

- 代码减少了等待期间不必要的连接和独立唤醒。Hysteria2、TUIC 在条件允许时延长保活间隔，发现会话丢失或设备休眠后临时恢复较保守的频率。节点主动发包会削弱收益。
- [历史 Linux 实验](../2026-12-25-four-cores/README.md)在 30 分钟里安排了 5 条消息和 3 次请求，按每次收发后信号保持 10 秒估算。Trojan 场景下 MINI-BOX 与 sing-box 分别为 8 次和 31 次唤醒、86 秒和 322 秒活跃时间。该实验未包含完整的手机系统和应用层每半小时约 15 KB 的任务。本轮也修正了两种连接的回收时机，不能把这些数值直接当作本次手机结果。
- [弱网模拟](../2026-12-25-mini-box-power-and-routing/Validation.md)里，低频保活时遇到 10 秒中断约五分之一的模拟时点未保住原连接，15 秒时约五分之二。模拟概率不能等同于真机掉线率。恢复后的新请求和原连接能否保住要分别统计。
- [12 月 23 日真机](../2026-12-23-evening-retention/README.md)曾发生系统因低内存回收 VPN 扩展，解锁没有自动恢复。[24 至 25 日拔电观察](../2026-12-25-unplugged/README.md)整机 421 分钟从 66% 到 62%，另有约 16 小时运行反馈。内核身份和全段事件不完整，不能把这次观察归功于当前 MINI-BOX。

## 验证记录

### 续跑与完整重跑

先从 25 日装机所用的源码快照找出被中断的部分。普通模式有 407 个顶层用例，竞态模式停止时已有 391 个通过、2 个跳过，剩余 14 个全部补跑通过。核对了包名和用例名，两个集合不重叠，具体名称见汇总数据的 `resumed`。这次续跑与下方新源码的整轮测试分开计数。

| 主机 Go 套件 | 顶层通过 | 含子测试通过 | 跳过 |
|---|---:|---:|---:|
| 装机快照，普通 | 406 | 1,438 | 1 |
| 装机快照，竞态中断前 | 391 | 1,380 | 2 |
| 装机快照，竞态补跑 | 14 | 35 | 0 |
| 合并后，独立 MINI-BOX 竞态 | 253 | 801 | 0 |
| 合并后，engine 和 minitun 普通 | 407 | 1,441 | 1 |
| 合并后，engine 和 minitun 竞态 | 406 | 1,418 | 2 |

表中含子测试的计数包括其父测试。普通、竞态和定向复测有重叠。普通构建单独跳过崩溃报告子进程入口，父测试验证了子进程。竞态构建还跳过该模式未启用的 Vision 测试，普通构建已通过。最终完整运行没有报告数据竞态。

**保留一次超时记录。** 修正回环地址后的第一次整合竞态运行中，`TestUnusedLostSessionIsOnlyClosed` 的 Hysteria2、TUIC 在空闲丢失会话后均收到新应答，耗时分别约 1.62、1.66 秒，超出 1 秒上限。当时有多套任务并行，原因未确证。未放宽门槛，未改动该测试或其实现。相同源码定向 3 轮共 6 个协议子测试均通过，再次完整运行也通过。该项仍值得在负载下跟踪。

### 构建和适用范围

- macOS ARM64，Go 1.26.12，Node 24.14.1。Stage 1、Stage 2 校验通过。应用侧 2,075 项通过，0 失败、0 跳过。最终源码在干净检出中通过了同样的应用测试，同时复核 Go 测试、静态检查和桥接模拟。两个内核都收到首次启动前的选点命令。
- 双内核竞态测试沿用[已记录的 ARM64 适配](../2026-12-25-unplugged/Validation.md)。只在测试用的 gVisor 副本中，用 `-overlay` 将 `pkg/sync/race_arm64.s` 中比较并交换操作读取新值的目标寄存器从 R1 改为 R2。独立 MINI-BOX、普通版、鸿蒙库和安装包均未使用这项替换。没有把原始 gVisor 的 ARM64 竞态构建记为通过。
- 用项目锁定的 ohos-go 工具链重新构建 OpenHarmony ARM64 原生库，ELF TLSDESC 校验通过。离线编译未签名调试 HAP，SDK 剥离符号后的原生库与包内库逐字节相同。Linux ARM64 专用测试程序仅交叉编译。没有发布安装包或操作手机。

### 如何复核

[Claude 工作快照](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/076a9178cae18a809387f5de5c4dcee4e213b1a6)与本地留存的原始树一致，已由 [5ef8af5](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/5ef8af55c6ed7d642ce0a123a2521ef9a931e4ed)合入。保留其后续修复，新增 19 文件的修复和测试。从 `618d469` 起累计包含 68 个文件，含两轮改动、测试和当时的文档。验证报告另交一次，不包含在自身补丁中。

- 累计补丁的 SHA-256 为 `a69390fb443843df0d1b775bfe9e532862409b67c6cd991c404f03d81e5af60a`。
- 目标源码树为 `fd29d052bae10d49493612e9c5e44d46f7bd608b`。累计补丁和从 `5ef8af5` 生成的增量差异均在各自的干净索引上通过检查，应用后得到同一棵树。
- 有完整提交历史时，在仓库根目录执行 `python3 -B tests/stage2/2026-12-26-mini-box-regression/verify.py` 可复核累计补丁、提交来源和源码树。它使用临时索引，不改工作区。已经检出本次提交的开发者无需再次应用补丁。

复现测试需要本地环回套接字。按[构建说明](../../../docs/client-v1-build-and-verification.md)准备依赖。下面的 `HOST_MOD` 指向离线主机模块文件，`RACE_MOD` 和 `RACE_OVERLAY` 指向上文说明的竞态专用文件，均用绝对路径。

```sh
python3 -B scripts/verify_stage1.py
python3 -B scripts/verify_stage2.py
node --test --test-concurrency=3 tests/stage1/*.test.mjs tests/stage2/*.test.mjs tests/stage2/2026-12-23-midday-retention/midday.test.mjs
(
  cd core/mini-box
  go vet ./...
  go test -race -count=1 -timeout=250s ./...
)
(
  cd core/linkflow-singbox
  tags=singbox,with_gvisor,with_quic,with_utls,with_embedded_certificate
  go vet -modfile="$HOST_MOD" -tags "$tags" ./pkg/engine ./pkg/minitun ./cmd/libsingbox
  go test -modfile="$HOST_MOD" -tags "$tags" -count=1 -timeout=720s ./pkg/engine ./pkg/minitun
  go test -race -modfile="$RACE_MOD" -overlay="$RACE_OVERLAY" -tags "$tags" -count=1 -parallel=8 -timeout=720s ./pkg/engine ./pkg/minitun
)
```

## 转为默认内核前的实机验证

1. 同一台手机、同一节点和规则，交替测关闭 VPN、sing-box 和 MINI-BOX 的拔电锁屏，记录各组至少一夜的整机电量、唤醒、流量和重连。定时查询开关单独分组。
2. 连续运行 24 至 72 小时，记录低内存预警、扩展退出与恢复。先在不打开 LinkFlow 的情况下发起新请求，确认实际收发和出口，区分连续在线、自动恢复和手动重连。
3. 在可控网络中复测短时丢网与 Wi-Fi 切换，覆盖 5、10、15 秒以及高负载后的首个请求。用浏览器和两个宿主验证实际分流，记录未选国内应用是否继续直连。

本报告只含汇总计数、测试代码和构建摘要，未附原始设备日志、节点配置或签名材料。
