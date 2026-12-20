# LinkFlow 测试

**[简化版三应用真机报告](stage2/2026-12-20-smart-routing/three-apps/README.md)** · 2026 年 12 月 20 日 · [36 次同步采样](stage2/2026-12-20-smart-routing/three-apps/tri-overlap.csv) · [浏览器出口对照](stage2/2026-12-20-smart-routing/three-apps/tri-pages.csv)

[当日测试汇总](stage2/2026-12-20-smart-routing/README.md)还收录了更新前的拔电观察、单宿主 YouTube 测试和简化版安装记录。各阶段使用的版本不同，请按报告中的提交编号核对。

[早期真机测试历程与 FD 对照表](../docs/device-test-history.md)汇总阶段一 6 项探针和阶段二前 4 轮实测。前 4 轮跨版本切网 10 次，其中 `4904a19` 连续测试 3 次。

| 要核对的内容 | 报告与证据 |
| --- | --- |
| 系统授权、建隧、分流和锁屏 | [阶段一报告](../docs/stage1-device-test-report.md) · [脱敏数据](stage1/device_evidence.json) |
| 首次真实转发和异常增长 | [阶段二首轮](stage2/2026-12-18/) |
| 工具链资源释放对照 | [第二轮](stage2/2026-12-18-round2/) · [复现](stage2/2026-12-18-round2/fd-repro/) |
| 修复入包、连接残留与恢复升级 | [第三轮](stage2/2026-12-18-round3/) · [复现](stage2/2026-12-18-round3/recovery-timing-repro.mjs) |
| 长冷却、连接回收、唤醒与故障模拟 | [第四轮](stage2/2026-12-18-round4/) · [脱敏数据](stage2/2026-12-18-round4/device_evidence.json) · [复现](stage2/2026-12-18-round4/round4-repro/) |

## 如何复核

真机操作见[阶段二手册](../docs/stage2-device-test-runbook.md)，长时间对照见[稳定性验收](../docs/stability-acceptance.md)。请先核对报告中的被测提交，再执行当时的用例。以下命令从该版本仓库根目录运行。

```sh
node --test tests/stage1/stage1_logic.test.mjs tests/stage2/stage2_core.test.mjs
python3 scripts/verify_stage2.py
```

第四轮的[补充用例](stage2/2026-12-18-round4/round4-repro/README.md)单独运行，部分断言用于复现尚未修复的问题。不能把模拟的次数或退出码合并到真机统计中。
