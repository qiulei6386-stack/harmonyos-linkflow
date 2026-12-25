# 验证记录 · 锁屏后短暂亮屏与低内存预警

基线 `04c4c0adcd382abe0c005e61bbbd1074e69b6641`，2026 年 12 月 23 日夜。修改只在本地工作树，未提交、未推送。结论见 [README](README.md)。

## 哪些验证过，哪些没有

| 环境 | 做了什么 | 能说明什么 |
|---|---|---|
| 模拟时钟（Node、Go `synctest`） | 运行真实的扩展、页面、控制器代码和 Go 控制器。时钟、屏幕事件、磁盘、系统接口是合成的 | 事件的响应顺序和次数 |
| Linux 本机回环 | 两个内核跑真实 TUN、合成节点、本地网站，读取 `/proc` | 核心自身的内存和首个请求耗时 |
| HarmonyOS 真机 | **没有做** | 是否少被回收、耗电、ArkTS 编译、签名装机都还不知道 |

本机没有 HarmonyOS SDK，ArkTS 只经过类型剥离后的运行测试和项目静态检查，**没有编译过**。

## 失败在前，修复在后

首个用例 `night23: a brief wake behind the lock screen leaves the core asleep` 按晚间记录的时间间隔重放。

| 代码 | [night23_brief_wake.test.mjs](../night23_brief_wake.test.mjs) |
|---|---|
| 基线 `04c4c0a` | 13 项中 11 项失败。通过的 2 项是「界面隐藏时查询数据」和「真实流量照常唤醒」，两版都应成立 |
| 本次修改 | 13 项通过 |

Go 侧的 `memory_relief_test.go` 用到新接口，基线上无法编译，不能算作失败对照。基线的归还计数无法区分预警与锁屏，由 `TestWarningAndLockAreToldApart` 复现：两种经过都得到 3。

恢复流程的回归 [vpn_loss_replay.test.mjs](../vpn_loss_replay.test.mjs) 在基线和修改后都是 58 项通过，说明这部分没有缺陷，新增的只是防回退。

## 离线检查

| 检查 | 结果 |
|---|---|
| Node 应用层回归（129 个文件） | 1,404 项通过，0 失败，0 跳过 |
| `verify_stage1.py`、`verify_stage2.py`、晚间 `verify.py` | 全部通过。Stage 2 见下方浅克隆说明 |
| Go 默认构建 | 116 项，115 通过，1 跳过 |
| Go 精简 sing-box 构建 | 235 项，226 通过，9 跳过 |
| Go 完整 sing-box 构建 | 244 项，235 通过，9 跳过 |
| Go QUIC 构建 | 284 项，272 通过，12 跳过 |
| Go QUIC 构建，开启竞态检查 | 284 项，272 通过，12 跳过，0 处数据竞争 |
| 真实 TUN（Linux） | 9 项通过 |
| mini-box 与 minitun | 通过，mini-box 根包和 `dnswire` 另跑竞态检查通过 |
| `go vet`（四种构建，另加 darwin/arm64 一种） | 通过 |
| Linux 动态库构建 | 通过。没有交叉编译鸿蒙版 |
| `git diff --check` | 通过 |

QUIC 构建跳过的 12 项里，9 项需要真实 TUN，已在独立网络命名空间里另跑。1 项是要手动开启的内存测量，2 项是供父测试调用的子进程入口。

不同构建会重复运行同一批测试，不应相加。

## 故意改坏的变体

共 347 个，每个只改坏一处，看测试能不能发现。**最终全部被发现。** 过程中有 3 个起初没被发现：

| 变体 | 原因 | 处理 |
|---|---|---|
| 忽略 sing-box 自己记的网站名 | 合并后名字表随每次最终应答更新，真实流程里结果相同。注释里的约定没有测试守着 | 补 `TestAddressNamesOnlyStandIn` |
| 正常结束会被改判成内存回收 | 只在系统通知时间略早于正常结束时才有差别，原用例只测了晚到 | 在原用例里补上早 400 毫秒的通知 |
| 同一次断线重复记录 | 合并后的控制器少了一条会重复触发的路径，最后一道防线没有直接测试 | 补一项直接测试 |

三处产品代码都没有错，补的只是测试。另有 12 个变体因代码搬到 `delivery_singbox.go` 而对不上，已移植到新位置并通过。2 个旧变体检查的是「预警时先读完整指标」，这一做法在基线里已经取消，因此删去。

## 复现命令

在工作树根目录运行。

```sh
node --test tests/stage2/night23_brief_wake.test.mjs tests/stage2/vpn_loss_replay.test.mjs
python3 -B scripts/verify_stage1.py
python3 -B scripts/verify_stage2.py
python3 -B tests/stage2/2026-12-23-evening-retention/verify.py
```

对照基线时，用 `git archive` 把 `04c4c0a` 导出到另一个目录，再设 `LINKFLOW_ROOT` 指向它，运行同一个测试文件。

Go 测试在 `core/linkflow-singbox` 下运行：

```sh
go test -timeout 6m -run 'WarningAndLock|EveryWarning|BriefWake|FirstTraffic|LateTraffic|SleepingSession|ReliefHolds' ./pkg/engine
```

内存对照只在 Linux 上可用，需要能创建网络命名空间。`LINKFLOW_MEMORY` 是每个阶段的静置秒数，设 `LINKFLOW_MEMORY_OLD=1` 则按改前的命令顺序运行：

```sh
LINKFLOW_MEMORY=125 unshare -Urn ./engine.test -test.v -test.timeout 6m -test.run 'TestMemoryScenarios/^mini-box$/^night-lit$'
```

**浅克隆注意事项：** 这份工作树是浅克隆，缺少 `verify_stage2.py` 用来比对历史归档的旧提交 `f9fa772`，直接运行会误报归档被改动。本次借用另一份本地仓库的 Git 对象目录（环境变量 `GIT_ALTERNATE_OBJECT_DIRECTORIES`，只读）后通过。完整克隆不需要这样做。

## 数据说明

- [work.csv](work.csv)：同一时序下的动作次数。「预警写快照」单独列出，前后相同。
- [memory.csv](memory.csv)：每个阶段静置 125 秒后的读数。浏览情形测两轮，其他各一轮。0.5 MiB 以内的差别不能当真。累计归还包含预警和锁屏两种来源。
- [first-request.csv](first-request.csv)：mini-box 亮屏后前两个请求的耗时。第 1 批对比两次编译的程序，第 2 批用同一个程序只换命令顺序。少数几次低于 1 毫秒，已换算。
- 第一批浏览数据因测量程序的时钟有误已作废重测，没有收入表中。
- 所有数据来自合成节点和本机，不含真实节点、域名、账户或设备信息。

## 局限

- 真实触发回收的阈值、系统当时的整机内存压力和亮屏来源都不知道。
- 104 MiB 换出内存来自哪里，离线查不出来。随后一轮加了 `goBytes`，真机采样一次就能看出核心占多少，见[记录](../2026-12-23-memory-share/README.md)。
- 模拟时钟下的次数不能换算成耗电。
- 每次亮屏少做的事情是否足以避免回收，没有证据。
