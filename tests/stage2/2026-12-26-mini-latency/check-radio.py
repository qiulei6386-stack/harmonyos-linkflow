#!/usr/bin/env python3
"""Check one verbose, single-core four-minute TestLockedRadio log per file.
Exit 0 only for complete runs with zero read failures and zero late messages.
Print no raw traffic, addresses, paths, or log fragments.
"""
import re
import sys
from pathlib import Path

counter = re.compile(r"^=(mini-box|sing-box)\s+connections of the waiting applications lost: (\d+), messages not answered in 5 seconds: (\d+)$", re.M)
total = re.compile(r"^=(mini-box|sing-box)\s+in 4m0s the radio is switched on (\d+) times, .*?; (\d+) packets up, (\d+) down, (\d+\.\d) KB$", re.M)
period = re.compile(r"^=(mini-box|sing-box)\s+-?\d+\.\d s\s+\d+\.\d s long\s+(\d+) up\s+(\d+) down\s+(\d+) bytes ", re.M)


def check(text):
    cores = re.findall(r"^=== RUN   TestLockedRadio/(mini-box|sing-box)$", text, re.M)
    if len(cores) != 1:
        return "unknown", "not-one-window", None, None
    core = cores[0]
    fail = (core, "incomplete", None, None)
    if not text.strip().endswith("\nPASS") or "FAIL" in text or "SKIP" in text:
        return fail
    if not re.search(r"--- PASS: TestLockedRadio/" + re.escape(core) + r" \(", text):
        return fail
    counts, sums, periods = counter.findall(text), total.findall(text), period.findall(text)
    if len(counts) != 1 or len(sums) != 1 or not periods:
        return fail
    if any(row[0] != core for row in counts + sums + periods):
        return fail
    _, n, up, down, kb = sums[0]
    if int(n) != len(periods):
        return fail
    tx, rx, size = [sum(int(p[k]) for p in periods) for k in (1, 2, 3)]
    if tx != int(up) or rx != int(down) or abs(size / 1000 - float(kb)) > 0.050001:
        return fail
    lost, late = map(int, counts[0][1:])
    return core, ("counter-anomaly" if lost or late else "clean"), lost, late


def main(paths):
    if not paths:
        print("Usage: python3 check-radio.py LOG [LOG ...]", file=sys.stderr)
        return 2
    ok = True
    print("sample,core,result,read_errors,late_messages")
    for idx, path in enumerate(paths, 1):
        try:
            result = check(Path(path).read_text(encoding="utf-8"))
        except (OSError, UnicodeError, ValueError):
            result = ("unknown", "invalid", None, None)
        print(idx, *(x if x is not None else "" for x in result), sep=",")
        ok = ok and result[1] == "clean"
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
