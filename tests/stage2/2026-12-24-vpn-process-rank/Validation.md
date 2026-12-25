# 验证记录 · 内存不足时不再第一个被结束

基线 `04c4c0adcd382abe0c005e61bbbd1074e69b6641` 加前几轮未提交的修改，2026 年 12 月 24 日。只在本地工作树，未提交、未推送。结论见 [README](README.md)。

## 依据从哪里来

| 结论 | 来源 | 可信程度 |
|---|---|---|
| 12 月 22 日至 23 日的 8 次，系统给的原因都是低内存。4 次确认被结束的是 VPN 进程，其中 2 次查到界面进程还在。另外 4 次的旧版没有记下是哪个进程 | 之前几轮的真机记录 | 手机上的事实 |
| 12 月 24 日零点前后又有一次 | 使用者早上看到的提示 | 没有拿到这一次的系统记录 |
| 内存不足时按排名结束，没有进程连着的扩展为 500 | OpenHarmony 公开源码 [resourceschedule_memmgr](https://github.com/openharmony/resourceschedule_memmgr) | 主干代码，与手机版本可能不同 |
| 没人连着时 500，连着并且界面在前台时 100，界面在后台时 400 | [NekoBox4Harmony 的修改](https://github.com/xiaoli8571/NekoBox4Harmony/pull/9)，HarmonyOS 7.0.0.111 上量的 | 别人的手机，没有写明是否锁屏 |
| 界面没有长时任务时为 380，退到后台约 2 秒后冻结 | [XDial 的修改](https://github.com/Jchen-oss/XDial/pull/10) | 别人的手机 |
| 连着并且界面在后台：先是 400，约 3 分钟后 480。再持有长时任务：300。模拟进程退出后，后台 8.9 秒连回 | [ArkClash 的记录 0038](https://github.com/VOD-Studio/ArkClash/blob/main/docs/adr/0038-bind-vpn-host-and-background-keep.md)，11 月 26 日，API 26 | 别人的手机。锁屏最长观察 24 分钟 |
| 「计算任务」类型：300，没有被暂停，不用造流量。自动生成的调试签名带有那项受限权限 | [ArkClash 的记录 0059](https://github.com/VOD-Studio/ArkClash/blob/main/docs/adr/0059-phone-task-keeping-and-notice-channel.md)，Pura 70 Ultra，HarmonyOS 7.0.0.111 | 别人的手机，没有写观察了多久 |
| 「数据传输」类型：空闲约 45 分钟后因速率低被暂停，VPN 进程停在 480，隧道没有断，最长观察约 80 分钟 | [XDial 的修改](https://github.com/Jchen-oss/XDial/pull/10)，7.0.0.111 | 别人的手机 |
| 「数据传输」类型：静置几分钟就被暂停 | [TunBox 的问题 15](https://github.com/xiaoli8571/TunBox/issues/15) | 别人的手机，没有写流量多少 |
| 手机上申请「计算任务」需要受限权限 | [OpenHarmony 长时任务指南](https://github.com/openharmony/docs/blob/master/zh-cn/application-dev/task-management/continuous-task.md)、[受限权限说明](https://github.com/openharmony/docs/blob/master/zh-cn/application-dev/security/AccessToken/restricted-permissions.md) | 官方文档 |
| 数据传输低于 16 kB/s 满 60 秒，任务会被结束，建议每 60 秒发一次大于 16 kB 的数据 | [HarmonyOS SDK 常见问答](https://www.cnblogs.com/HarmonyOSSDK/p/19186304)，与工单答复一致 | 和上面两部手机的结果对不上，实际多久暂停要在自己的手机上量 |
| 连着以后，一次两分钟的观察里 16 个进程被结束，VPN 还在 | [MeshArc 的修改](https://github.com/flypigJ/MeshArc/pull/22) | 别人的手机，时间很短 |
| 系统网络服务只替名单里的应用建立这种连接 | 公开源码 [communication_netmanager_ext](https://github.com/openharmony/communication_netmanager_ext) | 主干代码。它是不是工单说的「低内存保护」，只是推测 |

LinkFlow 自己在手机上的数值**还没有量过**。

## 哪些验证过，哪些没有

| 环境 | 做了什么 | 能说明什么 |
|---|---|---|
| Node 模拟 | 真实的界面代码、`ConnectionController.ets`、`SystemProbeService.ets` 和 VPN 扩展在一部模拟手机里一起跑。系统的连接、排名和结束进程的规则按公开源码写 | LinkFlow 什么时候连、什么时候放手、不会自己重启 VPN |
| Linux | 核心读取自己进程的 `oom_score_adj`，改成 400、500 后再读 | 导出里的数值是当时的真实值 |
| TypeScript 类型检查 | 改动前后各检查一遍，另按公开接口声明检查了新增的连接类 | 没有新的类型问题。这不等于 ArkTS 编译 |
| HarmonyOS 真机 | **没有做** | 排名是否真的改变、锁屏后能否联网、能否过夜，都还不知道 |

本机没有 HarmonyOS SDK，ArkTS **没有编译过**。手机上的应用能否读取自己的 `oom_score_adj` 也没有验证。读不到时导出为 -1，不影响使用。

## 失败在前，通过在后

[vpn_process_link.test.mjs](../vpn_process_link.test.mjs) 共 44 项。

| 代码 | 结果 |
|---|---|
| 本轮之前 | 41 项失败，3 项通过 |
| 现在 | 44 项通过 |

失败的 41 项并不都是旧毛病的证据：

| 项数 | 在旧代码上为什么失败 |
|---:|---|
| 7 | 模拟手机里 VPN 的数值是 500，内存不足时比其他后台应用先被结束 |
| 4 | 核心启动失败后第一次点「连接」，停在「连接中」，没有连上。两个内核、启动时和运行中各一项 |
| 30 | 旧代码没有这条连接，也没有对应的导出项。它们守住新做法的边界，不能算旧毛病的对照 |

通过的 3 项本来就不该变：正常关闭界面、VPN 早已结束、锁屏一夜的开销。

## 离线检查

| 检查 | 结果 |
|---|---|
| Node 应用层回归 | 132 个文件，1,541 项通过，0 失败，0 跳过 |
| `verify_stage1.py`、`verify_stage2.py` | 通过 |
| 规则包校验 | 通过，版本仍为 `2026.12.18-r3` |
| Go 默认构建 | 139 项，138 通过，1 跳过 |
| Go 精简 sing-box 构建 | 274 项，264 通过，10 跳过 |
| Go 完整 sing-box 构建 | 283 项，273 通过，10 跳过 |
| Go QUIC 构建 | 326 项，313 通过，13 跳过 |
| Go QUIC 构建，开启竞态检查 | 326 项，313 通过，13 跳过，0 处数据竞争 |
| 真实 TUN（Linux） | 10 项通过 |
| mini-box 与 minitun | 通过，mini-box 根包、`dnswire`、`policy` 另跑竞态检查通过 |
| 原生桥接层两项（退出事件、节点指令） | 通过 |
| `go vet`（四种构建，另加 darwin/arm64 一种） | 通过 |
| Linux 动态库构建 | 通过。没有交叉编译鸿蒙版 |
| `git diff --check` | 通过 |

跳过的都是要真实 TUN（已另跑）、要手动开启的测量，或供父测试调用的子进程入口。

不同构建会重复运行同一批测试，不应相加。

## 故意改坏的变体

共 303 个，每个只改坏一处，**全部被测试发现**。

| 组 | 数量 | 内容 |
|---|---:|---|
| 本轮，界面与 VPN 进程 | 66 | 什么时候连、什么时候放手、系统拒绝以后、旧回调、只由连接创建的 VPN 进程、启动失败后的下一次连接、诊断导出 |
| 本轮，核心 | 4 | 读取和导出排名 |
| 前几轮 | 233 | 涉及这次所改文件的五组 |

第一遍有 2 个没有抓到，据此各补了一项测试：界面放手之前必须先清掉旧记录，VPN 进程不得改动别的会话的记录。

## 开销

模拟时钟下锁屏一夜，连着和不连着相比，定时器和执行次数完全相同，也没有多发一次连接请求。这不能当作真实耗电。

## 同时改正的一项旧测试

第一遍跑核心测试时，上一轮的 `TestBackupTakesOverFromANodeThatCarriesNothing` 在两种构建里各失败一次。

原因在测试。sing-box 第一次查询后，会另开一条连接，试探服务器能不能在一条连接上回答多个查询。机器忙时，测试没等它结束就让节点停止回应，这次试探就成了第三次真实的失败，核心因此开始检查节点。这个判断是对的。

让试探晚 100 毫秒，10 种节点全部以同样的信息失败。测试改成先等试探结束，推迟 0、100、700 毫秒都通过。产品代码没有动。其他 13 项相近的测试在推迟 150 毫秒时也都通过。

## 怎么关掉

删掉 `ConnectionController.ets` 里 `syncStateFromRuntime` 调用 `holdVpnProcess` 的那一处，界面就不会再连 VPN 进程，其他都不变。

## 怎么重跑

```bash
node --test tests/stage2/vpn_process_link.test.mjs
```

```bash
python3 scripts/verify_stage2.py
```

核心一侧，在 `core/linkflow-singbox` 里：

```bash
go test -count=1 -timeout 60s -run TestMetricsTellTheRankWhenMemoryRunsShort ./pkg/engine/
```
