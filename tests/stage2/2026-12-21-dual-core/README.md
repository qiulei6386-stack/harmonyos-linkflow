# LinkFlow 双内核真机对照与修复记录

**候选 mini-box 锁屏保活未通过。** 锁屏后第 60 秒原 VPN 进程和隧道仍在，第 176 秒已确认两者消失。Wi-Fi 仍可用，磁盘状态过期。没有证据能说明是内核自行退出、系统终止或其他原因。两个版本、两种内核共 12 次 Wi-Fi 短时断开恢复成功。测试只接管华为浏览器，手机由 USB 供电。

## 查看实测

[真机报告](Report.md) · [华为技术回复解读](Huawei-notes.md) · [实测前的验证](Validation.md) · [故障后的离线修复和验证](Followup.md)

| 文件 | 行数 | 可核对的内容 |
| --- | ---: | --- |
| [浏览器](browser.csv) | 105 | 公开页面、出口对照、随机正文 |
| [资源](resources.csv) | 195 | 会话、切网、文件描述符和恢复原设置 |
| [后台和锁屏](background.csv) | 30 | 亮屏空闲、休眠和失联后的旧记录 |
| [系统](system.csv) | 37 | 系统隧道、路由、断开和异常 |

下载本目录，在本地运行 `shasum -a 256 -c SHA256SUMS.txt` 和 `python3 verify_results.py`。脚本仅使用这四张表，结尾显示的 FAILED 是当晚锁屏测试的结果。可查看[复算代码](verify_results.py)和[文件清单](SHA256SUMS.txt)。

## 源码与复现

当前 develop 已包含实际代码改动。下方补丁用于从 [53de3a3](https://github.com/qiulei6386-stack/harmonyos-linkflow/commit/53de3a372a6bb3f284b89e893190c144c2127424) 的独立副本复现，请勿在已合入的分支重复应用。归档报告中的本地树标识和提交状态均为当时记录。

1. [当晚实测的完整增量](linkflow-dual.patch)覆盖 23 个文件。另附[冷启动选点重放](cold-page.mjs)、[84 项结果](cold-page.json)与[网络事件顺序样例](network-order-cases.mjs)。
2. [真机失联后追加的离线修复](followup-offline.patch)覆盖 18 个文件，涉及状态核对、写入失败重试、退出记录与 DNS 更新。本轮手机未安装此增量，不能依据单元测试认定锁屏故障已修复。
3. [历史重放脚本适配](replay-compat.patch)补足多出口重放脚本的依赖。仓库同步更新了该脚本的校验值，保留原先的测量数据和断言。

尚需在同一手机、同一节点、相同分流规则下补齐双内核锁屏和唤醒对照。使用电池时另做无 VPN 基线，失联的时段不能用于比较省电效果。
