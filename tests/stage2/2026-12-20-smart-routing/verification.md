# 单开关简化版验证记录

2026 年 12 月 20 日 · [测试汇总](./README.md) · [机器可读记录](./verification.json)

## 源码与补丁

| 项目 | 结果 |
|---|---|
| 应用补丁前的 develop 提交 | `71fe58963d45f7c1176ccaec51066e245a129f57` |
| 简化版源码提交 | `91f12eb61bbc93e70cbb9a287b5f0e4092322619` |
| 应用补丁后的 Git 源码树 | `69c7b2869dced658d7cdd58eb0bbf9cb8b36f519` |
| [完整补丁](./LinkFlow-20261220-smart-routing.patch) | 76,565 字节，4 个 ArkTS 文件与 4 个测试文件，其中新增 2 个测试文件 |
| 补丁 SHA-256 | `bc10e1ae3abc6802cd00368602b2cbdd1b777e5bd1c4feb290314747f9aafb2e` |

已在干净基线副本上应用补丁，逐一核对构建清单中的 381 个文件。重新生成的补丁与归档补丁逐字节相同。补丁只包含源码和离线测试，测试资料随下一次提交归档。

## 离线回归

使用 Node.js 24.24.0 运行 Stage 1 和 Stage 2 的全部 Node 测试。构建前与干净副本复跑均为 579 项通过，0 失败、0 取消、0 跳过。两个新增文件的 26 项测试已计入总数。

| 检查 | 结论 |
|---|---|
| [界面与确认](../simple_routing_ui.test.mjs) · 7 项 | 单开关入口、取消、重连、会话变化、待确认修改和保存失败路径通过。通过源代码检查与方法模拟验证，未执行真机点击。 |
| [分流存储与系统配置生成](../simple_smart_switch_store.test.mjs) · 19 项 | 三项应用名单、去重与顺序、重启、旧设置恢复、无效备份、保留例外、写入失败回滚通过。即使保留单独的应用规则，生成的 VPN 名单仍只有这三项。 |
| Stage 1 静态检查 | 通过。核对了 24 个 JSON 或 JSON5 文件、100 个 ArkTS 文件、资源和权限等。 |
| Stage 2 综合检查 | 通过。包含规则、应用目录、工具链、核心接口和历史测试资料检查。首次在只有文件快照的副本上复跑时，脚本缺少历史提交。补齐 Git 历史后按原脚本复跑通过，未改动旧档案。 |

## 编译、签名及安装

DevEco Studio 26.0.0 Release 构建了 arm64-v8a 调试包，版本为 1.0.0-beta.1，版本码 1000100，签名后大小为 57,423,369 字节。已核对签名与前版匹配，压缩包完整，编译模块已更新，签名前后模块和两份原生库的内容一致，核心 ELF 检查通过。

编译日志有 60 条 ArkTS 警告，前版同样为 60 条。警告涉及异常处理、设备能力、弃用接口和隐私窗口权限，另有模块版本格式和原生编译参数提示。此次调试构建未对商店发布条件作出结论。

在原手机上覆盖安装。安装前 LinkFlow VPN 正在运行，安装使其断开。原应用安装记录保留，更新时间已变化，版本匹配。设置、节点和分流文件均存在，分流文件与安装前逐字节一致。未读取或公开真实节点内容。安装完成时未发现 LinkFlow VPN 扩展进程或系统隧道路由，未自动重连。

## 离线复现

在已检出本目录且有完整历史的仓库根目录执行以下命令，另建独立工作目录。以下命令只用于从旧基线复现源码。更新后的 develop 已包含这份补丁，勿重复应用。

```sh
git worktree add --detach ../linkflow-smart-check 71fe58963d45f7c1176ccaec51066e245a129f57
cp tests/stage2/2026-12-20-smart-routing/LinkFlow-20261220-smart-routing.patch ../linkflow-smart-check.diff
cd ../linkflow-smart-check
git apply --check --index --whitespace=error-all ../linkflow-smart-check.diff
git apply --index --whitespace=error-all ../linkflow-smart-check.diff
git write-tree
node --test tests/stage1/*.test.mjs tests/stage2/*.test.mjs
python3 -B scripts/verify_stage1.py
python3 -B scripts/verify_stage2.py
```

核对 `git write-tree` 与表中源码树一致。构建和签名另需本机开发环境与本地调试配置。

## 安装后的真机验证

[三应用同测报告](./three-apps/README.md)已补充同时入隧、浏览器出口对照和微信直连观察。上面的机器可读记录保留安装结束时的状态。

## 仍需实测

- 在两个宿主内分别验证每款目标应用的独立出口，补测 QQ 等未选应用。
- 验证实际网络故障时的备用节点切换、重新连接、状态回执以及长时间锁屏后的首个请求。
- 同一设备、同一版本分别做开启和关闭 VPN 的拔电对照，测量额外耗电。
