"""Validate the paired results using only the published observations (Python 3)."""
from pathlib import Path
from statistics import median
from collections import defaultdict
import csv
import math

directory = Path(__file__).resolve().parent

def rows(name):
    with (directory / name).open(encoding="utf-8", newline="") as f:
        yield from csv.DictReader(f)

def key(row, series=None):
    return (int(row["series"] if series is None else series), int(row["round"]), row["side"] if "side" in row else row["variant"])

observations = defaultdict(list)
for r in rows("timings.csv"):
    samples = observations[key(r), r["scenario"]]
    assert int(r["rank_start_1"]) == len(samples)+1
    samples.append(int(r["elapsed_ns"])/1e6)
checks = set()
for r in rows("series.csv"):
    group = key(r)
    expected = 400 if r["scenario"] == "requests_in_a_row" else 600
    assert r["first"] == ("updated" if (group[0]-1+group[1])%2 else "control")
    assert group[2] in {"control", "updated"}
    assert int(r["route_named"]) == int(r["tls_resumed"]) == expected+21
    assert (int(r["tls_full"]),int(r["procs"]),int(r["measured_fetches"])) == (1,5,expected)
    checks.add((group,expected))
assert len(checks) == len(observations) == 96

summary = {r["metric"]: r for r in rows("joined.csv")}
for stem,kind,size,indices in [
    ("requests_in_a_row","sequential",400,{"p50_ms":200,"p95_ms":380,"p99_ms":396,"max_ms":399}),
    ("page_of_40_requests","concurrent",15,{"page_p50_ms":7,"page_p90_ms":13,"page_max_ms":14})]:
    totals = {}
    for series,folder in enumerate(["first","second"],1):
        for r in rows(folder+"/"+stem+"-raw.csv"):
            group = key(r,series)
            seq = observations[group,kind]
            assert len(seq) == size and sorted(seq) == seq and min(seq) > 0
            assert (group,400 if size==400 else 600) in checks
            for metric, index in indices.items():
                assert float(r[metric]) == seq[index]
            if size == 400:
                for limit in (3,5,8,10,15,20):
                    assert sum(t >= limit for t in seq)/4 == float(r[f"slow_ge_{limit}ms_pct"])
            totals[group] = r
    assert len(totals) == 48
    for metric in set(r)-{"round","variant"}:
        pairs = [(float(totals[s,i,"control"][metric]),float(totals[s,i,"updated"][metric])) for s in (1,2) for i in range(12)]
        line = summary[metric]
        assert int(line["updated_lower"]) == sum(y < x for x,y in pairs)
        assert int(line["n"]) == 24
        for i, label in enumerate(["control_median","updated_median"]):
            assert math.isclose(float(line[label]),median(pair[i] for pair in pairs),abs_tol=0.00000051)
        if all(x for x,y in pairs):
            assert round(median((y/x-1)*100 for x,y in pairs),3) == float(line["paired_delta_median_pct"])
print("OK: 96 runs, 19,200 individual requests and 720 concurrent pages, 24 pairs per scenario.")
