# 独立复现

使用可信的源码副本、Go 1.25 以上版本和可运行竞态检测的本地工具链。本次使用 Go 1.26.12。以下命令在本目录执行。OLD 指向 d0c04ce 的干净检出，NEW 指向本次提交的独立检出。两个目录均使用绝对路径。

## 分流和 DNS

```sh
bash replay.sh "$OLD"
bash replay.sh "$NEW"
```

旧版预期以非零状态退出并列出复现的失败项。新版应输出 40 次通过、一个 60,000 步时序用例通过、160 次压力子场景通过。脚本将模块复制到临时目录运行，不覆盖原仓库。保留临时目录中的复验日志供本机查看。

- [出口有效期](exit_live_offline_test.go)覆盖 TCP、UDP、缓存重放、切网和重置。[共享计数和过期](exit_aging_offline_test.go)检查解析顺序。[路由模型](lease_sim_test.go)核对随机时序。
- [独立 DNS 查询](reset_unbatched_offline_test.go)比较普通小包、大包软重置和大包切网。[并发用例](soft_reset_stress_test.go)需要本次补丁的新测试夹具。
- [原始基线统计](before.csv)保留原有对照测试。[本次独立复跑](comparison.csv)只比较 4 个复现用例的关键场景，不重复汇总父项及其子项。

## TUN 读循环

先按[上轮引擎验证说明](../../2026-12-22-dual-core/Validation.md)准备本地只读模块文件和已缓存的 sing-box v1.14.9 依赖。MOD 指向含本地 replace 的临时模块文件绝对路径，临时模块文件不入库。

```sh
python3 -B readloop.py "$OLD" "$MOD" before
python3 -B readloop.py "$NEW" "$MOD" after
```

[重放脚本](readloop.py)通过 Go overlay 将读取循环的底层读取替换为[测试输入](tun_read_test.go)。第一秒持续返回 ENOBUFS，然后成功一次，后续返回 EAGAIN，等待过程中发出停止信号。每组 10 轮。原有 TUN 连接和平台调用均不需要启动。[实测计数](readloop.csv)来自这两个固定版本。后续若重构读取循环，请重新审核替换点。

## 完整回归

在 NEW/core/mini-box 执行 `go vet ./...` 与 `go test -race -count=1 ./...`。在 NEW/core/linkflow-singbox 执行下列命令。全量测试需要本机回环监听。

```sh
tags=singbox,with_gvisor,with_embedded_certificate,with_utls
go vet -modfile="$MOD" -tags "$tags" ./pkg/engine ./pkg/minitun
go test -race -modfile="$MOD" -tags "$tags" -count=1 ./pkg/engine ./pkg/minitun
```
