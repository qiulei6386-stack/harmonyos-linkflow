"""Check the published counts and pairings with the Python standard library."""
import csv
import hashlib
import json
from pathlib import Path
from statistics import median

root = Path(__file__).resolve().parent

def records(name):
    with (root / (name + ".csv")).open(encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f))

for line in (root / "SHA256SUMS").read_text().splitlines():
    digest, name = line.split("  ", 1)
    assert Path(name).name == name
    assert hashlib.sha256((root / name).read_bytes()).hexdigest() == digest, name

routes = [r for r in records("routing") if r["sample"] == "prior773"]
assert len(routes) == 12
for row in routes:
    assert int(row["domestic_total"]) + int(row["overseas_total"]) == 773
    if row["version"] == "verified":
        assert int(row["late_exit_including_neutral"]) == 0
    if row["core"] == "mini-box":
        assert int(row["domestic_via_node"]) == {"baseline": 7, "verified": 5}[row["version"]]
        assert all(int(row[key]) == 0 for key in ("overseas_direct", "scored_incomplete", "overseas_names_seen_by_domestic_dns"))

for stage, expected in (("before", 104), ("after", 82)):
    soa = [r for r in records("soa") if r["version"] == stage]
    assert len(soa) == 5
    assert all(int(r["soa_89"]) + int(r["soa_12"]) == int(r["soa_101"]) for r in soa)
    assert median(int(r["soa_101"]) for r in soa) == expected

for r in records("micro"):
    ns = [float(x) for x in r["samples_ns"].split()]
    assert len(ns) == int(r["runs"]) and median(ns) == float(r["median_ns"])

for name, columns, count in [
    ("requests", ["core", "round", "node_tickets_enabled"], 40),
    ("bulk", ["version", "round", "direction", "parallelism"], 48),
    ("radio", ["protocol", "core"], 8),
]:
    rows = records(name)
    assert len(rows) == len({tuple(r[c] for c in columns) for r in rows}) == count
for r in records("radio"):
    assert int(r["window_s"]) == 240
    print(r["protocol"], r["core"], r["bursts"], r["waiting_connections_lost"])
for r in records("performance"):
    for label in ("before", "after"):
        assert float(r[label+"_min"]) <= float(r[label+"_median"]) <= float(r[label+"_max"])
stats = json.loads((root/"validation.json").read_text())
assert stats["app_tests"]["pass"] == stats["app_tests"]["tests"] == 2075
print("Verified summary files, routing totals, measurement pairs and sample medians.")
