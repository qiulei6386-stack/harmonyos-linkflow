# 验证记录 · 内存归属、Play 下载与空闲耗电

基线 `04c4c0adcd382abe0c005e61bbbd1074e69b6641` 加当晚未提交的锁屏短暂亮屏修改，2026 年 12 月 23 日深夜。只在本地工作树，未提交、未推送。结论见 [README](README.md)。

## 哪些验证过，哪些没有

| 环境 | 做了什么 | 能说明什么 |
|---|---|---|
| Node、Go 模拟 | 两个内核的配置和 App 预览，用随包规则判断 Play 的两步；诊断导出的字段 | 走哪条路、导出什么 |
| Linux 本机回环 | 核心动态库单独加载后的内存；两个内核在真实 TUN 上空闲时的 CPU；TUIC 拒绝密码 | 核心自身的开销和连接次数 |
| HarmonyOS 真机 | **没有做** | 真机上核心占多少内存、Play 能否下载、耗电、ArkTS 编译都还不知道 |

本机没有 HarmonyOS SDK，ArkTS **没有编译过**，只经过类型剥离后的运行测试和项目静态检查。

## 失败在前，通过在后

| 测试 | 对照的代码 | 现在 |
|---|---|---|
| [daily_f6_diagnostics_export.test.mjs](../daily_f6_diagnostics_export.test.mjs) | 本轮之前：9 项中 1 项失败，缺 `goBytes` | 9 项通过 |
| [play_store_downloads.test.mjs](../play_store_downloads.test.mjs) | 撤回的那版：6 项全部失败。本轮之前：6 项通过 | 6 项通过 |
| `TestPlayStoreDownloadsTakeOneWay`（Go，两个内核各 2 项） | 撤回的那版：智能分流的 2 项失败，另 2 项通过 | 4 项通过 |
| `TestMiniQUICRefusals`（QUIC 竞态构建，10 个进程同时跑） | 改测试前：600 次失败 8 次 | 1,200 次通过 |

`TestProcessMemoryTellsTheCoresShare` 用到新字段，在旧代码上无法编译，不能算失败对照。它由下面 5 个内存变体守住。

Play 的回归在本轮之前的代码上就通过，说明产品没有这个缺陷，它只防以后改坏。

## 离线检查

| 检查 | 结果 |
|---|---|
| Node 应用层回归（130 个文件） | 1,410 项通过，0 失败，0 跳过 |
| `verify_stage1.py`、`verify_stage2.py` | 通过 |
| 规则包校验 | 通过，版本仍为 `2026.12.18-r3` |
| Go 默认构建 | 117 项，116 通过，1 跳过 |
| Go 精简 sing-box 构建 | 237 项，228 通过，9 跳过 |
| Go 完整 sing-box 构建 | 246 项，237 通过，9 跳过 |
| Go QUIC 构建 | 286 项，274 通过，12 跳过 |
| Go QUIC 构建，开启竞态检查 | 286 项，274 通过，12 跳过，0 处数据竞争 |
| 真实 TUN（Linux） | 9 项通过 |
| mini-box 与 minitun | 通过，mini-box 根包、`dnswire`、`policy` 另跑竞态检查通过 |
| `go vet`（四种构建，另加 darwin/arm64 一种） | 通过 |
| Linux 动态库构建 | 通过。没有交叉编译鸿蒙版 |
| `git diff --check` | 通过 |

跳过的都是要真实 TUN（已另跑）、要手动开启的测量，或供父测试调用的子进程入口。

不同构建会重复运行同一批测试，不应相加。

## 故意改坏的变体

共 117 个，每个只改坏一处，**全部被测试发现**。

| 组 | 数量 | 内容 |
|---|---:|---|
| 本轮 | 16 | Play 两步 10 个，其中包含撤回的那种改法；内存归属 5 个；TUIC 被拒后重试 1 个 |
| 上一轮 | 48 | 短暂亮屏、预警记账 |
| 更早 | 53 | 涉及这次所改文件的两组 |

## 空闲时的核心

Linux 真实 TUN，先走一点流量，再静置 120 秒，统计核心进程所有线程。「静默连接」指已建立但不传数据。

| 内核 | 档位 | 连接 | 唤醒次数 | CPU 毫秒 |
|---|---|---|---:|---:|
| mini-box | 低功耗 | 无 | 78 | 0.7 |
| mini-box | 低功耗 | 6 条静默 | 188 | 7.7 |
| mini-box | 锁屏 | 无 | 101 | 3.2 |
| mini-box | 锁屏 | 6 条静默 | 111 | 5.2 |
| sing-box | 低功耗 | 无 | 9 | 0.4 |
| sing-box | 低功耗 | 6 条静默 | 91 | 5.8 |
| sing-box | 锁屏 | 无 | 200 | 2.1 |
| sing-box | 锁屏 | 6 条静默 | 329 | 9.8 |

各测一次，组间差异不能当真。唤醒主要是 Go 运行时短促的自检，以及系统对 TUN 的探测和应用自己的 TCP 保活，每次都极短。

## 复现命令

在工作树根目录运行：

```sh
node --test tests/stage2/play_store_downloads.test.mjs tests/stage2/daily_f6_diagnostics_export.test.mjs
```

在 `core/linkflow-singbox` 下运行，第一条要 Linux，第二条要带 `singbox` 标签和对应的 `go.mod`：

```sh
go test -timeout 2m -run TellsTheCoresShare ./pkg/engine
go test -timeout 2m -tags singbox,with_gvisor,with_embedded_certificate -run PlayStore ./pkg/engine
```

工作树是浅克隆，`verify_stage2.py` 要借用另一份本地仓库的 Git 对象目录才能比对历史归档，做法见[上一轮记录](../2026-12-23-night-retention/Validation.md)。

## 局限

- Play 会卡住的条件来自社区报告，Google 没有公开说明。缓存的域名和地址是按报告写的样例，没有访问真实服务。
- 国内 IP 列表读不出来时，会改用内置的应急列表。它不含 Google 在国内的地址段，这时两步可能走不同的路。没有改。
- 动态库那 3 MiB 是 Linux 版的实测。鸿蒙版的加载器和页面策略不同，数值会有出入。
- CPU 时间来自 Linux，不能换算成手机耗电。
