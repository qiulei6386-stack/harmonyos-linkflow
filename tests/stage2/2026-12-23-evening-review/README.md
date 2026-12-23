# 12 月 23 日晚间 · 断联与保活复核

**本地候选版可进入真机复测。** 还没有验证整夜保活，也没有测量拔电后的整机耗电。现有证据不能证明系统低内存回收已经解决。此次只做离线验证，未更换手机上的版本。

## 核对的三个版本

- 基线为 `develop` 的 [527a9c4](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/527a9c4e6d036940806fefe8b5435b17e43a3949)。[午间三次回收记录](../2026-12-23-midday-retention/README.md)发生在升级到该基线之前。
- Claude 交付了 85 个文件的变更。复核时从基线提取独立副本，逐文件用 SHA-256 比对了这批修改。新增内容包括断开原因与手动恢复、内存预警处理、空闲连接释放、TUIC 保活和 DNS 地址映射。
- 本页记录在另一份本地副本上补充的修复与回归。原始 Claude 工作目录和已安装应用保持原样。详见 [分组结果](results.csv)。不同配置会重复执行同名用例，不能相加当作独立场景数量。

## 影响用户的情况

| 场景 | 在 Claude 原始交付上复现的现象 | 本地候选版的处理与检查 |
|---|---|---|
| 系统设置中关 VPN 后恰好恢复 Wi-Fi | UI 冻结、外部停止通知晚于网络恢复，或者先关闭自动重连后再打开，都可能触发一次非预期启动 | 重建前核对同一代、同一请求的扩展退出记录，撤销这次连接意图。两个场景在模拟系统里均为零次启动。系统重新拉起扩展但缺少一次性配置的既有恢复路径保留 |
| 系统迟到或乱序报告退出 | 首页时间可能不更新，统计可能把崩溃当作系统回收，记录超过 16 条后还可能覆盖正确结论 | 只接受该会话时间范围内更早的有效证据，去重并一起修正页面和计数。没有证据时显示未知 |
| 锁屏后出现内存预警 | 同步读完整指标会推迟释放请求。六条静默连接、没有新流量时，相隔 19 秒的两次预警仍可重复触发归还 | 先提交轻量请求，稍后只给同一会话的有效快照追加预警，保留采样时间。避免二次无效归还，有新传输时仍会重新评估 |
| 两个服务共用地址，应用连接时不提供网站名 | sing-box 从 DNS 缓存返回原网站结果，内核重启后可能仍按另一个网站直连或使用主节点。SVCB 地址提示也存在丢失 | 同时覆盖同步和异步缓存命中、SVCB、旧地址冲突、到期和延迟回调。明确指定节点的合成样例在重启前后都使用指定出口 |
| 在智能分流与全局模式之间切换 | mini-box 返回相同的智能配置时可能复用之前的地址和 QUIC 映射。sing-box 全局模式可能拒绝发往隧道解析器的无域名 853 请求 | 经过不使用映射的模式即清除会话间缓存，限制拦截范围。回归保留同配置的正常恢复能力 |

正常停止和用户撤权都优先于自动恢复。若系统直接终止整个 VPN 扩展，内核自身没有运行机会。候选版在界面恢复后核实状态并提供「重新连接」，不能保证锁屏中自行重新建隧。域名与地址映射只在进程内使用，数量和有效时间有限。进程退出后不会保留。

## 怎样理解内存数字

[Claude 原始 Linux 回环数据](../2026-12-23-midday-followup/memory.csv)共 176 行，每个场景、版本、内核各两轮。以下是应用补充修复前的 Linux 独立内核进程 RSS，单位 MiB。模拟锁屏且未收到预警，停止传输 23 秒后再等 30 秒，对应数据中的 `lock, no warning` 和 `30 s later`。

| 内核 | 基线两次 | Claude 修改后两次 | 均值变化 |
|---|---|---|---|
| mini-box | 36.2 / 36.0 | 27.6 / 27.8 | 减少 8.40 MiB |
| sing-box | 35.2 / 34.2 | 30.3 / 30.4 | 减少 4.35 MiB |

仍在传输的锁屏初期，mini-box 两轮分别为 40.1 和 38.4 MiB，高于基线的 36.2 和 36.0 MiB。上述数字不包含鸿蒙应用框架和 ArkTS 运行时。本机只复核了这份数据，未重复 Linux TUN 测量。

本次还改了采集 FD 分类时的内存使用。此前会把可读取的套接字表展开到内存里。现在逐行检查，只保存本进程需要的分类，找齐即结束。表不可读或无法匹配时按未知计。合成 4,096 行 TCP 表，三次基准中位数从每次分配 1,508,161 字节降至 4,136 字节，从 4,143 次分配降至 4 次。测量只覆盖解析这张表的 Go 分配量，不代表每次节省这么多常驻内存。数据见 [基准记录](socket-sample.csv)。

## 安装包检查

原构建的 Go 模块替换信息包含工作站路径，编译器的 `-trimpath` 没有清掉这部分信息。改用构建目录内的相对模块路径，保留原依赖版本检查。打包脚本会在动态库含本地绝对路径时中止。用两份目录单独编译得到的原生库逐字节相同。这里只比较原生库，未要求 HAP 的压缩时间戳一致。

## 复跑与验收

在 macOS arm64 上使用 Node 24.24.0、Go 1.26.12 和项目指定的鸿蒙工具链。Go 完整构建按项目脚本使用本地依赖、AnyTLS 适配和第三方源码目录。APP 使用仓库内未签名配置。设备测试、签名、安装与发布都不在本次复核范围内。

```sh
python3 -B scripts/verify_stage1.py
python3 -B scripts/verify_stage2.py
node --test --test-concurrency=5 tests/stage1/*.test.mjs tests/stage2/*.test.mjs tests/stage2/2026-12-23-midday-retention/midday.test.mjs
(cd core/mini-box && go test -count=1 -race ./...)
(cd core/linkflow-singbox && go test -count=1 ./pkg/engine)
(cd core/linkflow-singbox && go test -run '^TestCrashReportSurvivesTheProcess$' -count=100 ./pkg/engine)
(cd core/linkflow-singbox && go test -bench '^BenchmarkSocketSample$' -benchmem -benchtime=250ms -count=3 -run '^TestSocketSample' ./pkg/engine)
bash scripts/build_libsingbox_ohos.sh
(cd app && hvigorw --mode module -p module=entry@default -p product=default -p buildMode=debug assembleHap --no-daemon --offline)
```

以下在 `core/linkflow-singbox` 下运行。`HOST_MOD` 为按项目准备的本机 Go 依赖清单路径，mini-box 指向同一候选树。

```sh
tags=singbox,with_gvisor,with_quic,with_utls,with_embedded_certificate
go vet -modfile="$HOST_MOD" -tags "$tags" ./pkg/engine ./pkg/minitun ./cmd/libsingbox
go test -modfile="$HOST_MOD" -tags "$tags" -count=1 ./pkg/engine ./pkg/minitun
go test -modfile="$HOST_MOD" -tags "$tags" -count=1 -race ./pkg/engine ./pkg/minitun
```

已修正崩溃测试子进程过早正常结束的竞态。独立入口 `TestCrashReportChild` 只由父用例在单独进程中启动，直接枚举时会跳过。100 次父用例均通过。打包后再次验证了 ARM64 动态库、TLS 描述符、11 个必需导出以及 getifaddrs 和 freeifaddrs 的导入。

### 仍需真机回答的三个问题

1. 同一手机、节点、应用范围和 Wi-Fi，分别验证两个内核。锁屏跨过此前最长的 5 小时 27 分后，在不先打开 LinkFlow 的情况下验证一次新请求，并核对进程、隧道和会话是否仍在。
2. 分开验证系统关闭、网络中断、进程被回收。分别记录能否保持断开、能否恢复业务、首页能否正确解释退出原因。华为浏览器、出境易与卓易通的实际出口应单独核对。
3. 同机、相近电量与时长，分别做关闭 VPN、sing-box、mini-box 的无 USB 供电对照。记录整机掉电、亮屏时间、主动使用和网络变化。缺少对照前不作省电排名。
