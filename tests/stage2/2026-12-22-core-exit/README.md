# 核心退出事件的本机端到端检查

编译真实的 `napi_init.cpp`、`singbox_loader.cpp` 和真实 Go 内核，在 Node 里加载，用一对本地套接字模拟 TUN。HarmonyOS 的 hilog 与网络接口用 `stub/` 和 `net_stubs.cpp` 代替。不需要手机、节点或网络。

检查四件事：正常会话不报事件；TUN 到达 EOF 后，不做任何查询也会收到一次事件，且会话号正确；用户主动停止不报；清除监听后不再回调。

需要 Go 1.26、C++17 编译器、Node 头文件，以及已缓存的 Go 依赖。`MOD` 是临时 .mod 文件的绝对路径，准备方法见 `../2026-12-22-dual-core/Validation.md`。

```sh
MOD=/abs/path/offline.mod bash run.sh
```

它不能证明 HarmonyOS 上的线程调度、进程冻结或系统回收行为。
