# 锁屏断联定向排查

基线为 LinkFlow develop 的 c886b0e。结果来自本地程序模拟，不含新增真机结果。

## mini-box 单包写入可导致整个数据面退出

在 Darwin/arm64 以本地 AF_UNIX 数据报套接字对模拟 TUN，缩小发送缓冲区并让真实 miniInstance.emit 写入一包 1,400 字节数据。系统拒绝这一个包并返回 EMSGSIZE，随后同一系统描述符仍可发送 48 字节。原版发生如下情况。

- backend_mini.go 的 emit 在遇到不属于瞬态列表的错误后直接调用 fail。
- alive 立即变为 false。普通包大小错误触发了关闭全局转发栈和引擎的路径，计数为 0 个丢弃、1 个错误。
- 独立补丁仅将这种特定写入错误视为单包丢弃。原有路由策略不变，不重发被拒绝的包。EOF 或永久性描述符错误仍按原逻辑处理。下一包在同一个 miniInstance 上写入并由另一端正常收到。
- 如上游持续产生尺寸不支持的包，仍需排查 MTU 与分片。单包丢弃无法解决 MTU 配置问题。

[补丁与完整回归用例](mini-single-packet.patch)在 c886b0e 版本的项目根目录通过 `git apply --check`。候选版使用 Go 1.26.12 与测试覆盖文件，不改动工作副本。基线 2 项通过、超长包用例失败。候选 3 项各跑 50 次，150 项次通过，无跳过，启用竞态检测。测试包括原有 TUN 所有权及 EOF 回归。

这一错误路径能解释原生数据面退出。它会经控制器通知错误，不直接执行操作系统进程退出。昨晚没有记录到 EMSGSIZE，不能把单包问题写成锁屏时 VPN 扩展进程消失的原因。

## 页面隐藏

[复现实验](visibility.mjs)运行项目中的 Index.clientHide、aboutToDisappear、ConnectionController.onVisibilityChanged、onPowerSampled、evaluateAndNotifyPowerPolicy、dispose 和真实 PowerPolicyEngine。页面服务、通知、定时器与命令传递使用内存替身，覆盖已连接、正在重试、正在连接三种状态。

- 启用允许后台运行时，3 组均没有调用停止，进入 screen_off，关闭界面轮询，只发送功耗模式指令。
- 禁用允许后台运行时，3 组均在页面隐藏时请求一次停止，符合开关语义。
- 结果见[6 组观测](visibility.jsonl)。在项目根执行 node --no-warnings /path/to/visibility.mjs . 可复验。

此处没有模拟内存回收、平台调度、页面之外的异步事件或实际进程管理。不能据此断言平台不会回收扩展，或认为锁屏保活已经通过。
