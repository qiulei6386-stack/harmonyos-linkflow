# 验证记录 · 流量不再跟着通知，通知可以不要

基线 `04c4c0adcd382abe0c005e61bbbd1074e69b6641` 加之前各轮未提交的修改，2026 年 12 月 25 日。只在本地工作树，未提交、未推送。结论见 [README](README.md)。

## 哪些验证过，哪些没有

| 环境 | 做了什么 | 能说明什么 |
|---|---|---|
| Node 模拟 | 真实的页面、控制器和 VPN 扩展在一部模拟手机里一起跑。手机按官方接口文档批准、拒绝、暂停、取消后台任务，没有任务时冻结界面进程 | 流量什么时候有、由谁产生，任务什么时候申请，设置里写什么 |
| 公网 | 这一轮没有连。向 223.5.5.5 提的问题没有变，上一次的测量见[那次的记录](../2026-12-24-background-keep/Validation.md) | |
| HarmonyOS 真机 | **没有做** | VPN 进程能不能自己发出这份流量、没有通知能不能过夜、耗电，都还不知道 |

本机没有 HarmonyOS SDK，ArkTS **没有编译过**，只经过类型剥离后的运行测试和项目静态检查。

## 失败在前，通过在后

| 测试 | 改前 | 现在 |
|---|---|---|
| [background_keep.test.mjs](../background_keep.test.mjs)，拿最终的测试跑这次改动之前的代码 | 344 项中 53 项失败 | 344 项通过，连跑 10 遍都一样 |

失败的 53 项大致是三类：通知被删、任务被暂停或界面进程不在时流量停了；没有「不显示系统通知」；导出和设置里没有次数和时间。

重放使用者做过的事：连接 2 小时后删掉通知，再等 14 小时，手机一直锁屏。

| | 流量，改前 | 流量，现在 | 任务 | VPN 进程的排名 | VPN |
|---|---:|---:|---|---:|---|
| 通知留着 | 28 次 | 28 次 | 在 | 300 | 在运行 |
| 通知被删掉 | 0 次 | 28 次 | 没有了 | 400 | 在运行 |
| 不显示通知 | 没有这种方式 | 28 次 | 从未申请 | 400 | 在运行 |

排名是模拟手机按公开源码算的，数字越大，内存不足时越先被结束。模拟手机不会自己因为内存不足结束进程。

## 离线检查

| 检查 | 结果 |
|---|---|
| Node 应用层回归 | 137 个文件，2,048 项通过，0 失败，0 跳过 |
| `verify_stage1.py`、`verify_stage2.py` | 通过 |
| 规则包校验 | 通过，版本仍为 `2026.12.18-r3` |
| TypeScript 类型检查 | 411 条变 414 条，页面仍是 42 条。变动的都在两个服务文件里，原因是检查器不认识系统接口和定时器函数，与已有的同类 |
| 原生桥接层两项（退出事件、节点指令） | 通过 |
| `git diff --check` | 通过 |
| Go | 没有改动，没有重跑。最近的结果见 [mini-box 转发](../2026-12-25-mini-box-forwarding/Validation.md) |

因为流量换了进程、设置多了一行，下面这些旧测试跟着改过：

| 测试 | 改了什么 |
|---|---|
| [background_keep](../background_keep.test.mjs) | 流量由 VPN 进程产生，和任务无关。原来“任务没了流量就停”的断言反过来了 |
| [locked_failover](../locked_failover.test.mjs) | 锁屏时的定时器从 0 个变成 1 个，就是这个半小时。系统不批准任务时，以前没有流量，现在有 |
| [extension_retention](../extension_retention.test.mjs) | VPN 进程多加载一个模块 `KeepTraffic` |
| [vpn_process_link](../vpn_process_link.test.mjs) | 两小时后的记录里多了流量的次数，其余字段和更新时间照样要求不变 |
| [task_lock_hint](../task_lock_hint.test.mjs)、[daily_f6_diagnostics_export](../daily_f6_diagnostics_export.test.mjs) | 设置多一行，导出多几个数字字段。照样检查里面没有地址和名称 |
| [refactor_lock_home_runtime_presenter](../refactor_lock_home_runtime_presenter.test.mjs)、[vpn_loss_replay](../vpn_loss_replay.test.mjs)、[manual_preset_vpn_e2e](../manual_preset_vpn_e2e.test.mjs) | 它们用单个方法拼出页面，要认识新增的一个方法。断言没有动 |

## 故意改坏的变体

最后一遍 63 个，每个只改坏一处，**全部被测试发现**：定时和收发 18 个，VPN 进程什么时候开始、停止和记录 15 个，控制器和两个进程之间的文件 13 个，设置、页面和导出 14 个，数据传输的通知 3 个。

中途漏掉过 8 个：

- 5 个是测试不够，补了用例。其中一个有实际意义：解锁后还没核对 VPN 在不在时，设置里不能先写“已生效”。
- 3 个是代码里有多余的步骤，删掉了：重复的条件、多余的一次写日志、多余的一次刷新。

## 开销

应用代码被叫醒的次数加文件操作，模拟手机，锁屏时每小时。不是耗电数字。

| | 界面，改前 | 界面，现在 | VPN 进程，改前 | VPN 进程，现在 |
|---|---:|---:|---:|---:|
| 计算任务 | 48 | 0 | 0 | 68 |
| 数据传输 | 58 | 12 | 0 | 68 |
| 不显示通知 | 没有这种方式 | 0，冻结 | | 68 |

68 次集中在每小时的两次流量里，两次之间一次都没有。比原来多的 20 次，是把次数和时间写进记录，这样进程随时被结束，早上也查得到最后一次流量在几点。

## 复现命令

在工作树根目录运行：

```sh
node --test tests/stage2/background_keep.test.mjs
```

对照旧代码，把 `LINKFLOW_ROOT` 指向旧的工作树：

```sh
LINKFLOW_ROOT=/abs/path/old-tree node --test tests/stage2/background_keep.test.mjs
```

全部应用层测试：

```sh
TZ=Asia/Shanghai node --test tests/stage1/*.test.mjs tests/stage2/*.test.mjs tests/stage2/2026-12-23-midday-retention/midday.test.mjs
```

工作树是浅克隆，`verify_stage2.py` 要借用另一份本地仓库的 Git 对象目录才能比对历史归档，做法见[更早的记录](../2026-12-23-night-retention/Validation.md)。

## 局限

- 模拟手机里的定时器总是准时，VPN 进程总能连上网络。真机上要看导出里的 `trafficRuns` 和 `trafficFailures`。
- 系统在通知被删掉时结束任务，这是按公开源码和官方文档模拟的。使用者那部手机当时有没有这样做，要看诊断导出。
- 设置页新增的一行没有在手机上渲染过，三种语言的文字只在代码里核对过。
