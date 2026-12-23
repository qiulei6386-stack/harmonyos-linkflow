# 12 月 23 日晚间候选版验证

**长时间后台保活未通过。** 本机重现了系统回收整个 VPN 进程。首页解释原因、清理旧状态和用户手动恢复通过。没有在拔电条件下测量续航。详见[真机报告](README.md)、[系统时间线](incident.csv)和[退出前快照](last-metrics.csv)。

## 版本和范围

- 基线为 [develop 的 527a9c4](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/527a9c4e6d036940806fefe8b5435b17e43a3949)。[完整源码补丁](LinkFlow-527a9c4-evening.patch)含 94 个文件，在干净基线上可独立应用。应用、内核、构建脚本及回归测试也已按文件合入。已经使用本次提交的开发者不必再次叠加补丁。
- 装机时的候选树含 93 个改动文件。与本次完整补丁相比，之后只补了 [Go 测试中的管道修正](../../../core/linkflow-singbox/pkg/engine/exit_first_test.go)和[原始环境的验证结果](../2026-12-23-names-across-restarts/Validation.md)。应用与内核运行代码一致。部分历史记录中的「未提交」和「未操作手机」描述对应当时的离线阶段。
- 源码保留正式包名。本机为保留原节点和设置沿用已安装调试包的身份，用同一签名原地升级。SDK 验签、证书与 Profile 一致性、权限集合、模块和打包后 ARM64 原生库均已检查。签名安装包及签名配置不在仓库中。
- 真机记录和本说明属于补丁之外的验证资料。测试手机仅让华为浏览器进入隧道，结束时恢复原来的三应用分流和连接。没有改全机路由范围、切换系统网络或读取其他应用内容。

## 离线验证

| 检查 | 结果 |
|---|---|
| 补丁复放 | 干净基线通过 `git apply --check --index`，实际应用后 Git 文件树与合并前的暂存树一致 |
| Stage 1、Stage 2 校验和应用层回归 | 两阶段检查通过，1,385 项通过，0 失败，0 跳过 |
| mini-box 独立竞态检查 | 10 个包，200 项通过，0 失败 |
| 双内核、QUIC 及 minitun | 候选版常规和竞态各 274 项通过，各跳过 1 个供父进程调用的子进程入口 |
| 管道退出测试 | 修正重复取得文件描述符的问题后，`TestMiniExitCauseSurvivesMetricsFirst` 开启竞态检查重复 100 次通过 |
| 真机数据复算 | 5 份 CSV 复核通过。21 个自然熄屏观察时段采样点中，前 17 次原 VPN 进程与隧道在场，后 4 次均缺失 |
| 构建与安装 | 晚间候选版完成本机编译、签名、原地安装及原始数据一致性验证 |

[离线复核与复跑命令](../2026-12-23-evening-review/README.md) · [分组统计](../2026-12-23-evening-review/results.csv) · [套接字解析基准](../2026-12-23-evening-review/socket-sample.csv) · [Linux 回环内存数据](../2026-12-23-midday-followup/memory.csv) · [退出与迟到事件回归源码](../vpn_loss_replay.test.mjs)

离线回归覆盖双内核共享逻辑、内存预警响应、手动撤销与恢复的先后顺序、DNS 缓存及进程退出归因。不同配置和复跑涉及同一测试，不累加为独立场景。Linux 回环和本机竞态数据不能外推为 HarmonyOS 整机耗电或保活时长。

## 核验方法

在本目录运行以下命令。复算只读取已脱敏的 CSV，核实各表数据和系统时间差，不会启动客户端或访问网络。

```sh
shasum -a 256 -c SHA256SUMS
python3 -B verify.py
```

如需单独检查源码补丁，在干净的 `527a9c4` 工作树中运行以下命令。把 `PATCH` 指向已下载的补丁文件。

```sh
git apply --check --index "$PATCH"
git apply --index "$PATCH"
git diff --cached --check
git write-tree
```

应用补丁后的 Git 文件树为 `9deabed038089058a7418e64d72789651b613ac3`。本次提交还包含开发分支首页索引和本目录，因此提交的整体文件树不同。
