# 双内核复测的版本与验证记录

## 对应版本

基线为 [c886b0e](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/c886b0ee32380d89c4cc8ff75a0dccb4afffe3a5)，Git 树为 `7f69adf9bf6dd14c56fe9b9581c8a0605ba3fb46`。[完整源码补丁](mini-single-packet.patch)只改一个 Go 文件并新增一个回归测试。独立副本通过 `git apply --index --check` 后应用补丁，得到 `e856ef9b48d92695951e3c85a19e86caa6f86147`，与真机实测源码树完全相同。加入本目录和根 README 后，提交的整体树标识会变化。已更新的 develop 不需要再应用补丁。

DevEco 本地编译、同签名兼容安装通过。真机使用原调试版身份保留数据。该操作没有改变仓库里的正式包名。设备和应用授权资料均未纳入交付。

## 验证结果

| 项目 | 观测 |
| --- | --- |
| [真机数据复算](check_compare.py) | 95 行序号连续，8 组解码正文和双向流量匹配，13 次内核回执符合浏览器范围及策略。两核前 240 秒各 8 个配对点。最终配置文件与备份一致，临时备份已清除 |
| [超大包、EOF、TUN 所有权](Analysis.md) | 修复前超大包用例失败。候选版 3 项各 50 遍，共 150 项次通过，无跳过 |
| 签名前 Go 竞态检查 | mini-box 149 项、engine 和 minitun 合计 121 项，各 3 遍。447 + 363 共 810 项次通过。两组 go vet 通过 |
| 提交前独立复跑 | 定向 150 项次通过。Go 全量另跑 1 遍，共 270 项通过，两组 go vet 通过。回环测试需要本机回环监听权限 |
| 应用与集成 | Node 24.14.1 一次完整运行 213 个套件，1,225 项通过，无跳过。阶段一和阶段二校验最终通过。阶段二检查原始历史归档，需要本地 Git 提交历史 |
| [页面隐藏](visibility.mjs) | 6 组复跑与 [JSONL](visibility.jsonl) 逐字节一致。允许后台时未触发停止。关闭后台时按设置触发停止 |
| [计时和功耗](idle-delay-evidence/README.md) | 两核离线统计复算通过，虚拟时钟输出与记录一致。以较短延迟提前降档在再次传输时未恢复应有档位，未采纳。没有电池续航结论 |

### 测试运行器的间歇性异常

本机首次补齐 Git 历史后的阶段二校验有一次在 screen_off_transfer.test.mjs 文件级别失败。独立使用 Node 默认测试进程运行该文件 15 次有 4 次失败，另用 TAP 输出运行 15 次有 3 次失败，捕获到子进程 SIGSEGV。改为同进程运行 15 次及直接运行 15 次均通过。阶段二完整复跑通过。保留此项以便继续排查。没有证据将主机测试进程退出与手机 VPN 扩展退出关联。

## 复核方法

在仓库根目录执行应用检查。阶段二需要能读取历史归档对应的提交。

```sh
python3 -B scripts/verify_stage1.py
python3 -B scripts/verify_stage2.py
node --test tests/stage1/*.test.mjs tests/stage2/*.test.mjs
node --test --test-isolation=none tests/stage2/screen_off_transfer.test.mjs
node --no-warnings tests/stage2/2026-12-22-dual-core/visibility.mjs .
```

在 core/mini-box 下执行 `go vet ./...` 和 `go test -race -count=1 ./...`。引擎回归使用 Go 1.26.12、本地缓存依赖、仓库固定版本 sing-box v1.14.9 与本目录 offline/offline.mod 和 offline/offline.sum 的临时副本。为副本添加指向本地 sing-box 检出的 replace 行。在 core/linkflow-singbox 下运行，MOD 为临时 .mod 文件绝对路径。

```sh
tags=singbox,with_gvisor,with_embedded_certificate,with_utls
go vet -modfile="$MOD" -tags "$tags" ./pkg/engine ./pkg/minitun
go test -race -modfile="$MOD" -tags "$tags" -count=1 ./pkg/engine ./pkg/minitun
go test -race -modfile="$MOD" -tags "$tags" -count=50 ./pkg/engine -run '^TestMini(SinglePacketTooLargeDoesNotRetireTun|BackendTunEOF|BackendTunOwnershipAndStats)$'
```

离线历史实验另用未应用本次补丁的 c886b0e 源码。请将该版本检出到单独目录。在本报告目录执行以下命令，BASE 为该旧版本目录。指纹脚本固定检查 251 个源文件，已打补丁的版本增加了一个回归文件，会被按设计拒绝。

```sh
shasum -a 256 -c SHA256SUMS
python3 -B check_compare.py
python3 -B offline/source_check.py "$BASE"
(cd offline && python3 -B summarize.py)
(cd idle-delay-evidence && python3 -B verify.py)
```
