# 12 月 22 日晚的验证记录

[故障排查](README.md) · [自动化结果](results.csv) · [后台回收](exits.csv) · [连接采样](trio.csv) · [源码补丁](linkflow-recovery.patch)

## 修复前后的对照

在 macOS arm64、Go 1.26.12、Node 24.14.1、HarmonyOS API 26 环境验证。基线为 [e8b9d0a](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/e8b9d0aeda81b0167d11ef8f046de2d4127e1da4)。以下回归在本机运行。专项用例和完整套件有重叠，不能相加计算覆盖率。

| 专项 | 修复前通过 | 修复后通过 | 检查内容 |
| --- | ---: | ---: | --- |
| [退出诊断](../exit_role_teardown.test.mjs) | 4/8 | 8/8 | 退出码、事件延迟、时间脱敏、旧记录归因 |
| [三应用分流](../simple_smart_domain_priority.test.mjs) | 2/4 | 4/4 | 已知域名解析为国内地址、手动直连和指定出口优先级、范围外应用 |
| [熄屏传输](../screen_off_transfer.test.mjs) | 40/46 | 46/46 | 省电和热控下传输转空闲、静默降档 |
| [AnyTLS](../../../core/linkflow-singbox/pkg/engine/mini_anytls_interop_test.go) | 34/35 | 140/140 | 两组分别跑 5 和 20 轮，每轮七项，使用竞态检测和本机回环 |

[上轮报告](../2026-12-22-mini-box-review/README.md)保留首次冲突的两条调用路径。修复同时覆盖客户端与模拟服务端使用的依赖副本。未修改共享模块缓存，没有将冲突归因为手机被回收的原因。[界面内存回归](../ui_memory_pressure.test.mjs)覆盖释放可重建的缓存、重复回调和保留编辑内容。实际内存峰值仍待真机测量。

## 编译、签名与原地升级

- 阶段一和二检查均通过。应用测试通过 1,263 项，失败和跳过均为零。mini-box 和双内核引擎的 Go 静态检查通过。
- mini-box 竞态检测通过 185 项。引擎与 minitun 的常规、竞态检测各通过 185 项，各跳过子进程辅助入口 TestCrashReportChild。按 Go 顶层测试计数。单独执行 AnyTLS 的 20 轮全部通过。
- 再从基线独立应用本目录的补丁，23 个文件与安装版源文件逐个比对相同。提交前复跑时，受限环境无法在回环接口监听。放行本机回环后使用相同测试范围复核，统计见 results.csv 的 replay 行。未访问实际节点。
- 核对 ARM64 原生库、TLS 描述符、签名证书链、Profile 和权限。对重建的原生库单独去符号后与包内库逐字节相同。保留已安装应用的包标识和签名，桌面只保留一个 LinkFlow。首次安装时间未变，更新时间前进，升级前后的节点、设置和分流文件分别一致。版本名仍为 1.0.0-beta.2。
- 设备在熄屏时完成升级，原有 VPN 断开。升级前的请求、回收事件和三应用采样不计入新版联网结果。本目录不包含账号、节点、签名、应用数据、截图、设备标识或原始日志。

## 如何复核

本提交已含全部源码。若需从基线单独复现，可将补丁保存到仓库外，在干净的 e8b9d0a 副本依次运行 `git apply --index --check /path/to/linkflow-recovery.patch` 和 `git apply --index /path/to/linkflow-recovery.patch`。在本报告目录运行 `shasum -a 256 -c SHA256SUMS` 核对报告、数据和补丁。

应用层检查在含历史记录的仓库根目录运行。

```sh
python3 -B scripts/verify_stage1.py
python3 -B scripts/verify_stage2.py
node --test --test-concurrency=5 tests/stage1/*.test.mjs tests/stage2/*.test.mjs
(cd core/mini-box && go vet ./... && go test -race -count=1 ./...)
```

按[构建说明](../../../docs/client-v1-build-and-verification.md)准备工具链。先用 [build_libsingbox_ohos.sh](../../../scripts/build_libsingbox_ohos.sh) 生成当前版本的隔离依赖目录。以下主机检查复用该目录的依赖版本与校验文件，临时模块文件单独指向已打补丁的 AnyTLS 副本。需要已缓存的依赖和本地回环权限。

```sh
set -eu
cd core/linkflow-singbox
export GOWORK=off GOPROXY=off
tmp=$(mktemp -d)
mod="$tmp/verify.mod"
cp build/ohos_work/go.mod "$mod"
cp build/ohos_work/go.sum "$tmp/verify.sum"
go mod edit -modfile="$mod" -replace=linkflow.local/mini-box=../mini-box
go mod edit -modfile="$mod" -replace=github.com/anytls/sing-anytls="$PWD/build/ohos_work/sing-anytls"
tags=singbox,with_gvisor,with_quic,with_utls,with_wireguard,with_embedded_certificate
go vet -modfile="$mod" -tags "$tags" ./pkg/engine ./pkg/minitun ./cmd/libsingbox
go test -modfile="$mod" -tags "$tags" -count=1 ./pkg/engine ./pkg/minitun
go test -race -modfile="$mod" -tags "$tags" -count=1 ./pkg/engine ./pkg/minitun
go test -race -modfile="$mod" -tags "$tags" -count=20 -run '^TestMiniAnyTLS' ./pkg/engine
```

## 尚待真机验证

在相同节点和分流规则下分别验证两核。先确认出境易和卓易通内部应用各自发起的新请求是否到达预期出口，再检查国内服务直连。锁屏前记录内存、FD 和连接数，唤醒后先发新请求再打开 LinkFlow，避免把回到前台后的恢复计入锁屏存活。分别记录用户停止、系统回收、隧道消失和内核退出。拔电对照独立安排，USB 下的 CPU 采样不能换算成实际续航。
