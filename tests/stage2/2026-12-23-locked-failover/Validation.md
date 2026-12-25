# 验证记录 · 锁屏时自动换到备用节点

基线 `04c4c0adcd382abe0c005e61bbbd1074e69b6641` 加当晚两轮未提交的修改，2026 年 12 月 24 日凌晨。只在本地工作树，未提交、未推送。结论见 [README](README.md)。

## 哪些验证过，哪些没有

| 环境 | 做了什么 | 能说明什么 |
|---|---|---|
| Node 模拟 | 真实的 `Index.ets`、`ConnectionController.ets` 和 VPN 扩展在一部模拟手机里一起跑：锁屏、界面被冻结或退出、进程被系统重启、用户中途改设置 | 界面、VPN 进程和核心之间的配合 |
| Go 模拟时钟 | 判断器单独跑：何时怀疑、试探、更换、等待 | 规则和时间 |
| Linux 本机回环 | 两个真实核心，自建的十种 TCP 节点和 Hysteria2、TUIC，掐断节点后看请求从哪里出去 | 真实连接上的行为 |
| Linux 真实 TUN | 系统自己的连接经 TUN 进入核心，锁屏状态下掐断节点 | 整条数据通路 |
| 真实的原生桥接层 | 编译 `napi_init.cpp`、`singbox_loader.cpp` 和核心动态库，在 Node 里加载 | 界面侧的指令能送到核心 |
| HarmonyOS 真机 | **没有做** | 系统冻结界面后的实际表现、耗电、ArkTS 编译都还不知道 |

本机没有 HarmonyOS SDK，ArkTS **没有编译过**，只经过类型剥离后的运行测试和项目静态检查。

## 失败在前，通过在后

| 测试 | 本轮之前的代码 | 现在 |
|---|---|---|
| [locked_failover.test.mjs](../locked_failover.test.mjs) | 86 项中 80 项失败。通过的 6 项是本来就不该变的行为 | 86 项通过 |
| 节点断掉以后每隔几秒问一个域名（两个真实核心） | 45 秒里问了 7 次，没有一次得到回应 | 约 20 秒后得到回应，`TestDeadNodeIsReplacedInRealTime` |
| [核心启动前的指令](native/check.mjs)（真实桥接层） | 报 `CORE_LIBRARY_UNAVAILABLE`，指令丢失 | 两个内核都通过 |
| `TestLookupThatJoinsAnAttemptLate`（mini-box） | 失败，后来的查询被前一个连累 | 通过 |
| VPN 放弃后界面换备用节点 | 连上了却报失败并断开，包含在第一行的 80 项里 | 通过 |

判断器的 Go 测试用到新代码，在旧代码上无法编译，不能算失败对照。它们由下面的变体守住。

最后一次通读代码时又找到三处小问题，同样先写测试看到失败，再修：

- 关掉自动切换时，之前累计的失败次数没有清掉。重新打开后，一次失败就可能换节点。
- 用户在试探途中关掉功能，被记成「没有节点能用」。只影响统计。
- AnyTLS 备用节点恰好在核心停止的瞬间第一次被用到，会留下一个没人收走的定时器。

## 离线检查

| 检查 | 结果 |
|---|---|
| Node 应用层回归 | 131 个文件，1,497 项通过，0 失败，0 跳过 |
| `verify_stage1.py`、`verify_stage2.py` | 通过 |
| 规则包校验 | 通过，版本仍为 `2026.12.18-r3` |
| Go 默认构建 | 138 项，137 通过，1 跳过 |
| Go 精简 sing-box 构建 | 273 项，263 通过，10 跳过 |
| Go 完整 sing-box 构建 | 282 项，272 通过，10 跳过 |
| Go QUIC 构建 | 325 项，312 通过，13 跳过 |
| Go QUIC 构建，开启竞态检查 | 325 项，312 通过，13 跳过，0 处数据竞争 |
| 真实 TUN（Linux） | 10 项通过 |
| mini-box 与 minitun | 通过，mini-box 根包、`dnswire`、`policy` 另跑竞态检查通过 |
| 原生桥接层两项（退出事件、节点指令） | 通过 |
| `go vet`（四种构建，另加 darwin/arm64 一种） | 通过 |
| Linux 动态库构建 | 通过。没有交叉编译鸿蒙版 |
| `git diff --check` | 通过 |

跳过的都是要真实 TUN（已另跑）、要手动开启的测量，或供父测试调用的子进程入口。

不同构建会重复运行同一批测试，不应相加。

`verify_stage2.py` 里有一段归档场景只搬用控制器的一部分方法。这次在 [archived_repro_deps.mjs](../archived_repro_deps.mjs) 补了两个新方法名，归档本身没有动。

## 故意改坏的变体

共 233 个，每个只改坏一处，**全部被测试发现**。

| 组 | 数量 | 内容 |
|---|---:|---|
| 本轮，核心 | 67 | 怀疑和试探的条件、等待和次数限制、用户收回备用、专用节点、旧连接、锁屏时的开销 |
| 本轮，界面与 VPN 进程 | 49 | 指令何时下达、哪个进程说了算、保存的选择、提示、诊断导出 |
| 前几轮 | 117 | 涉及这次所改文件的四组 |

第一遍跑时漏了 9 个、另有 5 个自己写错编译不过，据此补了 Go 测试。界面侧补测试时还找出一个真实的小缺口：点连接之后、核心启动之前移除的备用节点，核心没有得到通知。已修好，12 项相关测试里修前 6 项失败。

## 备用节点平时的开销

Linux 真实 TUN，先走一点流量，再静置 60 秒。备用为 0 个或 8 个（八种协议各一），一直没有用到。

| 内核 | 档位 | 备用 | 唤醒次数 | CPU 毫秒 | 存活对象 MiB |
|---|---|---:|---|---|---:|
| mini-box | 锁屏 | 0 | 131 / 92 | 1.1 / 1.4 | 1.2 |
| mini-box | 锁屏 | 8 | 44 / 57 | 0.6 / 0.9 | 1.2 |
| sing-box | 锁屏 | 0 | 140 / 137 | 2.2 / 0.8 | 1.4 |
| sing-box | 锁屏 | 8 | 134 / 141 | 2.5 / 1.3 | 1.5 |
| mini-box | 低功耗 | 0 | 71 | 0.8 | 1.2 |
| mini-box | 低功耗 | 8 | 75 | 0.9 | 1.2 |
| sing-box | 低功耗 | 0 | 9 | 0.5 | 1.4 |
| sing-box | 低功耗 | 8 | 6 | 0.3 | 1.5 |

锁屏各测两次，低功耗各一次。有没有备用看不出差别，组间的差异来自测量本身。没有用到的备用节点不建立任何连接。

## 复现命令

在工作树根目录运行：

```sh
node --test tests/stage2/locked_failover.test.mjs tests/stage2/daily_f7_node_failover.test.mjs tests/stage2/daily_f6_diagnostics_export.test.mjs
```

对照旧代码，把 `LINKFLOW_ROOT` 指向旧的工作树：

```sh
LINKFLOW_ROOT=/abs/path/old-tree node --test tests/stage2/locked_failover.test.mjs
```

原生桥接层，`MOD` 的准备方法见[双内核记录](../2026-12-22-dual-core/Validation.md)：

```sh
MOD=/abs/path/offline.mod bash tests/stage2/2026-12-23-locked-failover/native/run.sh
```

以下在 `core/linkflow-singbox` 下运行。第一条不需要任何标签，后两条要带 `singbox` 标签和对应的 `go.mod`，并且要 Linux：

```sh
go test -timeout 1m -v -run 'DeadNodeIsReplaced$|NodeIsNotGivenUpFor|ChangesAreLimited|WhatTheUserAllows' ./pkg/engine
go test -timeout 3m -v -tags singbox,with_gvisor,with_embedded_certificate -run 'ReplacedInRealTime|ServiceKeepsItsNode' ./pkg/engine
unshare -Urn go test -timeout 3m -v -tags singbox,with_gvisor,with_embedded_certificate -run RealTunBackupTakesOver ./pkg/engine
```

工作树是浅克隆，`verify_stage2.py` 要借用另一份本地仓库的 Git 对象目录才能比对历史归档，做法见[更早的记录](../2026-12-23-night-retention/Validation.md)。

## 局限

- 节点都是本机上自建的，断法有四种：拒绝连接、没有回应、连得上但什么都不带回来、只有保活失败。真实运营商和防火墙可能有别的断法。
- 回环上的部分用例先给判断器记上两次失败，省去等待。不做任何预置的只有 `TestDeadNodeIsReplacedInRealTime`，它只用一种协议。
- 时间来自模拟时钟和 Linux。手机锁屏后系统会放慢应用，请求变少，发现得也就更晚。
- 试探只证明节点能带回加密 DNS 服务器的回应，不证明某个网站在新的出口地区能打开。
- CPU 时间来自 Linux，不能换算成手机耗电。
