# ohos-go 网卡查询 FD 复现

[本轮报告](../README.md) · [观测数据](../device_evidence.json) · [工具链补丁](../ohos-go-19667c7.patch) · [原始源码包](../fd-repro.zip?raw=true)

目标是隔离网卡和地址查询产生的资源消耗。程序只统计本进程打开的文件描述符，不联网、不读节点，不输出网卡名或地址。每个进程只执行一次。此处五个源文件与压缩包中 `probe/` 下的源码逐字节一致，另附实测构建使用的导出符号表 `exports.map`。

## 构建两个版本

1. 使用 LinkFlow `39071e276f744c0c282c0469e672a8983d24aa0b`、DevEco Studio 26.0.0 Release 和 [项目锁定的工具链](../../../../third_party/sing-box-lock.json)。分别准备两个独立的 ohos-go `19667c7abfc332f848b5bd1f293e4aeb0e9991a9` 副本，保留一份原版。在另一副本根目录用 `git apply --check` 检查上一级目录中的补丁，再用 `git apply` 应用。真机对照采用等价的临时 Go overlay，保持原工具链不变。
2. 每次编译使用对应副本的 `OHOS_GO_BIN`，核对 `"$OHOS_GO_BIN" env GOROOT`。参照[项目构建脚本](../../../../scripts/build_libsingbox_ohos.sh)设置目标、编译器和 sysroot。以下命令在本目录的临时副本内执行，输出目录 `OUT` 使用无空格的绝对路径，每个版本单独指定。构建产物留在仓库外。

```bash
export GOOS=openharmony GOARCH=arm64 CGO_ENABLED=1
export CC="$OHOS_NDK_HOME/llvm/bin/aarch64-unknown-linux-ohos-clang"
export CGO_CFLAGS="--target=aarch64-linux-ohos --sysroot=$OHOS_NDK_HOME/sysroot -D__MUSL__ -fPIC -O2"
export CGO_LDFLAGS="--target=aarch64-linux-ohos --sysroot=$OHOS_NDK_HOME/sysroot -Wl,-soname,libfdtest.so"
mkdir -p "${OUT:?set a separate output directory for each build}"
"$OHOS_GO_BIN" build -buildvcs=false -trimpath -buildmode=c-shared   -ldflags="-s -w -linkmode=external -extldflags=-Wl,--version-script=$PWD/exports.map"   -o "$OUT/libfdtest.so" experiment.go entry.go
```

3. 准备两个独立的 LinkFlow 测试副本。将下列文件替换到各测试副本中，保留项目的 NAPI 声明和其余依赖。诊断包无需打入 `libsingbox.so`。

| 本目录源码或编译产物 | 测试副本目标 |
| --- | --- |
| `EntryAbility.ets` | `app/entry/src/main/ets/entryability/EntryAbility.ets` |
| `Index.ets` | `app/entry/src/main/ets/pages/Index.ets` |
| `napi_init.cpp` | `app/entry/src/main/cpp/napi_init.cpp` |
| 各自的 `libfdtest.so` | `app/entry/libs/arm64-v8a/libfdtest.so` |

4. 原版诊断程序在应用 `filesDir` 生成 `lf_fd_diagnostic_original.json`。只在修正版的 `EntryAbility.ets` 中将这个文件名改为 `lf_fd_diagnostic_fixed.json`，便于区分结果。
5. 在已授权的测试设备上停止 VPN，使用本机调试签名依次安装、运行两个调试包。每次使用新的进程，分别获取对应的聚合计数。测试完毕删除测试生成的两个结果文件，恢复原版应用。安装包、账号和签名材料不入库。

## 判读

所有步骤应先检查 `ok`。空白计数、网卡查询、地址查询均各做 6 次。`control.delta`、`interfaces.delta`、`addrs.delta` 相对前一步，`afterGC.delta` 相对初始基线。本轮观察到原版依次为 0、+6、+6、+12，修正版均为 0。不同设备的绝对起始值可能不同。随后还需在完整 VPN 包重跑切网对照。
