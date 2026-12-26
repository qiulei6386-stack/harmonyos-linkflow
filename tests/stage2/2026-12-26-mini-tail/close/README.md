# DNS 关闭与断网测试复核

测试原先只等模拟 DNS 服务拨号完成。服务尚未读完整个请求时，测试可能已经关闭客户端，造成预期中的迟到响应根本没有发出。基线生产行为与这次测试失败的因果关系无法由此确定。

[延迟复现补丁](delay.patch)只在模拟服务端读取首帧前插入 40 毫秒调度延迟。原有迟到回复测试 3 次均等待失败。应用[同步修复](fixture.patch)后，保留相同的 40 毫秒延迟，关闭和断网两项各做 100 次竞态检测，共 200 次通过。新测试等到服务端完整读到查询，才允许关闭引擎或切换到离线，随后放行模拟回复并核对处理结果。

在两份干净的 cf5ece5 检出中复核。第一份只应用 delay.patch，第二份先应用 fixture.patch 再应用 delay.patch。两份分别在 core/mini-box 目录运行对应命令。最终完整补丁已包含同步修复，没有插入 40 毫秒延迟。

```sh
go test -race -count=3 -run '^TestALateAnswerAfterCloseRevivesNothing$' .
go test -race -count=100 -run '^(TestALateAnswerAfterCloseRevivesNothing|TestAQueryInFlightIsReclaimedWithItsNetwork)$' .
```
