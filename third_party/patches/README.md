# 第三方补丁管理目录（`third_party/patches/`）

本目录保存经过完整路径审计、SHA-256 锁定且纳入自动化构建校验的第三方源码补丁。**严禁直接在 LinkFlow 仓库根目录执行 `git apply`，亦严禁原地修改用户的全局 SDK 或系统 Go 环境。**

## 已登记补丁

| 补丁文件 | 适用仓库与提交 | 作用说明 | 应用方式 |
| --- | --- | --- | --- |
| [`0001-ohos-go-19667c7-fix-net-ifaddrs-fd-leak.patch`](./0001-ohos-go-19667c7-fix-net-ifaddrs-fd-leak.patch) | `star4277/ohos-go` @ `19667c7abfc332f848b5bd1f293e4aeb0e9991a9` (`v1.26.5-beta1`) | 修复 `src/net/interface_table_openharmony.go`（`interfaceTable` / `interfaceAddrTable`）在所有成功、异常与提前返回路径中未关闭 `ioctl` UDP 套接字及未释放 `getifaddrs` 原生链表的问题，并在 `src/net/cgo_unix_cgo.go` 增加空指针安全的 `_C_freeifaddrs` 封装。 | 由 [`scripts/build_libsingbox_ohos.sh`](../../scripts/build_libsingbox_ohos.sh) 自动调用 [`scripts/prepare_ohos_go_overlay.py`](../../scripts/prepare_ohos_go_overlay.py) 生成隔离 Go `-overlay`（或校验独立工具链副本已施加同版本补丁），并由 [`scripts/verify_tlsdesc_elf.py`](../../scripts/verify_tlsdesc_elf.py) 强制核验最终 `libsingbox.so` 导入 `freeifaddrs` 符号。 |

## 维护规范

1. 使用标准 Unified Diff 导出补丁至 `third_party/patches/NNNN-<short-name>.patch`。
2. 在 [`third_party/sing-box-lock.json`](../sing-box-lock.json) 中登记 `patchSha256` 以及每个目标文件的 `baseSha256`、`patchedSha256` 和 `requiredMarkers`。
3. 构建脚本在校验失败、上游提交不匹配、补丁损坏或目标产物未生效时必须明确中止，避免静默产出带泄漏的二进制。
