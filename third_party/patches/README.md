# 第三方补丁管理目录（`third_party/patches/`）

当前阶段二（`sing-box v1.14.9` + `ohos-go v1.26.5-beta1`）优先通过标准 `adapter.PlatformInterface` 与 `core/linkflow-singbox/` C-ABI 封装接入上游能力，**暂未对上游源码施加 `.patch` 补丁**（`patches: []`）。

若在本地 DevEco Studio / HarmonyOS 7.0 ARM64 实机编译测试中发现必须修改上游代码的情况（例如 musl syscall 或 `netlink` 权限兼容），请按如下规范记录：

1. 使用 `git diff > third_party/patches/0001-<short-name>.patch` 导出标准 Unified Diff 补丁。
2. 计算校验和：`sha256sum third_party/patches/*.patch`。
3. 将补丁文件名、适用组件、说明及 SHA-256 登记到 [../sing-box-lock.json](../sing-box-lock.json) 的 `patches` 数组。
4. 在 `scripts/build_libsingbox_ohos.sh` 中明确检查并按序应用，确保任意开发者可 100% 复现构建。
