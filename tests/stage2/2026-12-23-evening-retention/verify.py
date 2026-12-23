"""Check the redacted evening timeline against the recorded observations, offline."""
import csv
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent


def rows(name):
    with (ROOT / name).open(encoding="utf-8-sig", newline="") as stream:
        return list(csv.DictReader(stream))


def when(row):
    return datetime.strptime(row["设备时间"], "%H:%M:%S.%f")


timeline = rows("incident.csv")
assert list(map(when, timeline)) == sorted(map(when, timeline))
assert [row["类别"] for row in timeline] == [
    "TUN", "screen_off", "memoryWarnings", "SCREEN_ON", "SCREEN_OFF",
    "screen_off_idle_cooldown", "SCREEN_ON", "last_snapshot", "APP_KILLED",
    "delivered", "NO_VPN",
]
built, off, warning, wake1, off2, idle, wake2, last, killed, delivered, cleared = map(when, timeline)
for row in timeline:
    assert abs((when(row) - built).total_seconds() - float(row["建隧后秒"])) < 0.001
assert "processRole=vpn" in timeline[8]["观测"] and "LowMemoryKill" in timeline[8]["观测"]
assert (killed - off).total_seconds() == 3446.902
assert (killed - wake2).total_seconds() == 2.769
assert (killed - warning).total_seconds() == 51.773
assert (killed - last).total_seconds() == 2.734
assert (delivered - killed).total_seconds() == 968.909
snapshot, = rows("last-metrics.csv")
assert snapshot["快照时刻"] == timeline[7]["设备时间"]
assert (snapshot["FD"], snapshot["活跃连接"], snapshot["内存预警"]) == ("49", "6", "1")
observations = rows("observations.csv")
sleep = [e for e in observations if e["阶段"] in ("sleep", "sleep-last")]
assert len(sleep) == 21
assert all(e["VPN进程"] == e["隧道路由"] == e["同一进程"] == "1" for e in sleep[:17])
assert all(e["VPN进程"] == e["隧道路由"] == "0" for e in sleep[17:])
assert sleep[16]["时间"] == "19:28:14" and sleep[17]["时间"] == "19:33:14"
assert all(not e["新鲜FD"] for e in sleep if float(e["快照年龄秒"]) > 30)
assert sum(1 for e in observations if e["阶段"] == "lit-after-retry" and e["同一进程"] == "1") == 5
requests = rows("requests.csv")
assert [e["页面"] for e in requests] == ["bodycheck", "google", "baidu", "bodycheck"]
assert all(e["校验通过"] == "1" and int(e["隧道接收增量字节"]) > 0
           and int(e["隧道发送增量字节"]) > 0 for e in requests)
events = {row["事件"]: row for row in rows("events.csv")}
assert events["wake"]["时间"] < events["first-return"]["时间"] < events["retry-main"]["时间"]
assert "系统因内存不足" in events["first-return"]["首页文案"]
assert events["first-return"]["界面已断开"] == events["after-check"]["界面已断开"] == "1"
assert all(events["post-restoration"][k] == "1" for k in
           ("分流文件一致", "设置文件一致", "节点文件一致", "节点校验", "VPN与隧道可见", "白名单精确匹配"))
assert events["cleanup"]["已清临时副本"] == events["handoff"]["已撤销亮屏覆盖"] == "1"
print("PASS: recorded failure, manual recovery, and original configuration restored")
