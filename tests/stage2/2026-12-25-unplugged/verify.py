"""Check the redacted observations offline. No inference about uptime between samples."""
import csv
from datetime import datetime
from decimal import Decimal
from pathlib import Path

def read(name):
    with Path(__file__).with_name(name).open(encoding="utf-8", newline="") as source:
        return list(csv.DictReader(source))

def interval(rows, field):
    a, b = (datetime.fromisoformat(row[field]) for row in rows)
    return (b - a).total_seconds()

device = read("battery.csv")
minutes = interval(device, "observed_utc8") / 60
drop = int(device[0]["device_pct"]) - int(device[1]["device_pct"])
assert minutes == 421 and drop == 4
assert [r["linkflow_ranking_share_pct"] for r in device] == ["2", "2"]
energy = read("app-energy.csv")
assert len({(r["window_start_utc8"], r["window_end_utc8"]) for r in energy}) == 1
assert energy[-1]["window_end_utc8"] < device[-1]["observed_utc8"]
assert all(r["usable_for_overnight_delta"] == "false" for r in energy)
assert [Decimal(r["foreground_mAh"]) + Decimal(r["background_mAh"]) for r in energy] == [
    Decimal("34.80"), Decimal("33.96")
]
events = read("observations.csv")
pages = [r for r in events if r["evidence"] == "public_time_result"]
assert interval(pages, "timestamp_utc8") == 7 * 3600 + 19
assert [r["value"] for r in pages] == [r["device_pct"] for r in device]
assert [(r["value"], r["unit"]) for r in events if r["evidence"] == "user_report"] == [("16", "approx_hours")]
kills = read("vpn-exits.csv")
upgrade = next(e["timestamp_utc8"] for e in events if e["event"] == "in_place_upgrade")
assert len(set(r["occurred_utc8"] for r in kills)) == len(kills) == 5
assert sum(r["occurred_utc8"].startswith("2026-12-24") for r in kills) == 4
assert all(r["cause"] == "LowMemoryKill" and r["occurred_utc8"] < upgrade for r in kills)
print(f"{minutes:.0f} min, {drop} pp, {60*drop/minutes:.2f} pp/h, app delta unavailable, uptime self-reported")
