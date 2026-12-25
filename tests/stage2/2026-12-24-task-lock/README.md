# LinkFlow 离线加强 · 多任务加锁

2026 年 12 月 24 日 · 基线 `04c4c0adcd382abe0c005e61bbbd1074e69b6641`，叠加前几轮未提交的修改，最近一轮是[因内存不足被结束后自动重连](../2026-12-24-reconnect-after-low-memory/README.md) · 仅本地开发，未提交、未装机

**LinkFlow 不能替用户加锁，只能说明怎么做。** 设置里「自动重连」下面多了一行「多任务加锁」，写明操作步骤，也写明它防不了什么。简体、繁体、英文都有。

**手势还没有在 7.0 上确认。** 华为的说明写的是鸿蒙 6.0 和 6.1，而 LinkFlow 只能装在 7.0 上。发布之前要先在手机上拉一次。

## 为什么要加锁

一键清理会清掉 LinkFlow 的界面。VPN 要靠界面进程连着，才[不会排在最前面被系统结束](../2026-12-24-vpn-process-rank/README.md)。界面被清掉，VPN 又回到最前面。这部手机上，一键清理会不会连 VPN 一起结束，还不知道。

| 情形 | 加锁以后 | 依据 |
|---|---|---|
| 一键清理 | 不会关掉 LinkFlow | [华为说明，6.0 和 6.1](https://consumer.huawei.com/cn/support/content/zh-cn16070807/)，[公开接口文档](https://raw.githubusercontent.com/openharmony/docs/master/en/application-dev/reference/apis-ability-kit/js-apis-app-ability-missionManager-sys.md) |
| 上滑它的卡片 | 仍会关掉 | 同上 |
| 内存不足 | 仍可能关掉 | [公开的内存管理源码](https://github.com/openharmony/resourceschedule_memmgr)里，排名没有用到加锁。这是从源码里没有推断的，手机上的系统可能不同 |

## 为什么不能自动加锁

- 加锁的接口 `lockMission` 只给系统应用，还要 `ohos.permission.MANAGE_MISSIONS` 权限。
- 配置项 `unclearableMission` 能让卡片不可清理，但[文档写明](https://raw.githubusercontent.com/openharmony/docs/master/zh-cn/application-dev/quick-start/module-configuration-file.md)三方应用配置了也不生效。
- 没有找到普通应用能查询是否已加锁的接口。所以这一行不是开关，也不显示“已加锁”。

LinkFlow 没有因此申请新的权限。

## 真机要看的

前四项不用等新版本，手机上现在的 LinkFlow 就能试。

1. **看手势。** 进入多任务界面，把 LinkFlow 的卡片往下拉，看有没有出现小锁。如果手势不同，设置里的文字要先改。
2. **加锁后一键清理。** 先连接 VPN，再点一键清理。LinkFlow 的卡片应该还在，VPN 没有断。用 hdc 看，界面进程和 VPN 进程的进程号都不变。
3. **不加锁再做一次。** 看 VPN 会不会跟着断，就知道加锁值多少。
4. **锁会不会丢。** 重启手机、更新 LinkFlow 之后，各看一次小锁还在不在。
5. **看设置里的这一行。** 装上新版后，三种语言和大字号下，文字都应显示完整。

## 命令、统计与局限

```bash
node --test tests/stage2/task_lock_hint.test.mjs
```

| 检查 | 改之前 | 改之后 |
|---|---:|---:|
| 新增测试，5 项 | 1 通过，4 失败 | 全部通过 |
| 故意改坏的版本，11 个 | | 全部被测试发现 |
| 全部应用测试 | 1,689 通过 | 1,694 通过 |

改之前也通过的那 1 项，检查的是 LinkFlow 没有申请系统应用才有的权限。

- 测试只核对文字内容、这一行的位置，以及它不是开关。排版没有渲染过。
- 这里没有鸿蒙编译工具，ArkTS 没有编译过。
- 核心没有改动，没有重跑核心的测试。
