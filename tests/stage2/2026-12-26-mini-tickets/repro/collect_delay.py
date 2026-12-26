#!/usr/bin/env python3
"""python3 -B collect_radio.py lockFinal stressFinal > radio.csv

Group is a 1-based argument index. Never emits paths, addresses, or raw lines.
Status 0 = all clean, 1 = at least one complete but failed case,
2 = missing, malformed or inconsistent input (no partial CSV).
Old successful probes lack a millisecond timer. Those fields stay empty.
"""
import csv
import itertools
from pathlib import Path
import re
import sys

PAIRS = list(itertools.product(("mini-box", "sing-box"), ("trojan", "hysteria2")))
COUNTERS = {"echoed": "echo", "read_loss": "read-loss", "write_loss": "write-loss",
            "timeout_close": "timeout-close", "mismatches": "mismatch", "offline": "offline",
            "redials": "reconnected", "redial_errors": "redial-failed"}
EXTRA = ("attempted", "unanswered", "elapsed_ms", "overrun_ms", "over_window")


def check(cond):
    if not cond:
        raise ValueError


def fields(line):
    values = [s.split("=", 1) for s in line.split()[1:]]
    parsed = dict(values)
    check(len(parsed) == len(values))
    return parsed


def num(s):
    check(re.fullmatch(r"[0-9]{1,12}", s))
    return int(s)


def one(pattern, text):
    match, = re.findall(pattern, text, re.M)
    return match


def collect(group, core, protocol, text):
    check(one(r"^=== RUN +TestLockedRadio/(\S+)$", text) == core)
    verdict = one(r"^\s*--- (PASS|FAIL): TestLockedRadio/" + core + r" \(.*\)$", text)
    check(one(r"^--- (PASS|FAIL): TestLockedRadio \(.*\)$", text) == verdict)
    check(text.strip().splitlines()[-1] == verdict)
    summary = fields(one(r"^radio-summary .+$", text))
    check(summary["quick"] in ("true", "false"))
    quick = summary["quick"] == "true"
    seconds = num(summary["window_s"])
    check(seconds == 29 if quick else seconds > 0 and seconds % 60 == 0)
    legacy = all(key not in summary for key in EXTRA)
    row = dict(group=group, core=core, protocol=protocol, mode="quick" if quick else "standard",
               window_s=seconds, elapsed_ms=None, overrun_ms=None, over_window=None)
    events = [fields(l) for l in text.splitlines() if l.startswith("radio-event ")]
    for e in events:
        check(e["phase"] in ("warmup", "settle", "window", "postcheck"))
        check(e["action"] in set(COUNTERS.values()) | {"delayed-local-read"} |
              {"open", "opened", "fetch", "fetched", "screen_off", "begin", "wake"})
        num(e["at_ms"])

    def stage(action):
        return [e for e in events if e["action"] == action]

    for key in ("open", "opened", "fetch", "fetched"):
        check([num(e["slot"]) for e in stage(key) if e["phase"] == "warmup"] == list(range(6)))
    for a, b in (("open", "opened"), ("fetch", "fetched")):
        row["max_" + a + "_ms"] = max(num(y["at_ms"]) - num(x["at_ms"])
                                      for x, y in zip(stage(a), stage(b)))
    screen, = stage("screen_off")
    begin, = stage("begin")
    check(screen["phase"] == "settle" and begin["phase"] == "window")
    row["screen_off_ms"] = num(screen["at_ms"])
    row["window_start_ms"] = num(begin["at_ms"])
    check(row["window_start_ms"] >= row["screen_off_ms"])
    wakes = stage("wake")
    check(len(wakes) == (1 if quick else seconds // 60))
    check(all(e["phase"] == "window" for e in wakes))
    row["max_wake_lag_ms"] = max(num(e["lag_ms"]) for e in wakes)
    for key, action in COUNTERS.items():
        row[key] = num(summary[key])
        check(row[key] == len(stage(action)))
    expected = [3] if quick else [m % 6 for m in range(seconds // 60) if m % 11 in (3, 8)]
    row["sent"] = num(summary["sent"])
    if legacy:
        # The initial instrument counted attempts as sent. Actual sends
        # can only be inferred when every attempt has a verified echo.
        row["attempted"] = row["sent"]
        row["unanswered"] = row["attempted"] - row["echoed"]
        if row["unanswered"]:
            row["sent"] = None
    else:
        for key in EXTRA[:-1]:
            row[key] = num(summary[key])
        check(summary["over_window"] in ("true", "false"))
        row["over_window"] = int(summary["over_window"] == "true")
        check(row["elapsed_ms"] == 1000 * seconds + row["overrun_ms"])
        check(row["over_window"] == int(row["overrun_ms"] > 0))
        check(row["echoed"] <= row["sent"] <= row["attempted"])
    check(row["attempted"] == 12 + len(expected))
    check(row["unanswered"] == row["attempted"] - row["echoed"] >= 0)
    for phase, slots in (("warmup", list(range(6))), ("window", expected), ("postcheck", list(range(6)))):
        echo = [e for e in stage("echo") if e["phase"] == phase]
        if not row["unanswered"]:
            check([num(e["slot"]) for e in echo] == slots)
        row[phase + "_echoes"] = len(echo)
        row[phase + "_max_echo_ms"] = max((num(e["elapsed_ms"]) for e in echo), default=None)
    check(sum(row[p + "_echoes"] for p in ("warmup", "window", "postcheck")) == row["echoed"])
    lost, late = one(r"^=" + core + r" +connections of the waiting applications lost: (\d+), "
                     r"messages not answered in 5 seconds: (\d+)$", text)
    check(num(lost) == row["read_loss"] + row["write_loss"] and num(late) == row["timeout_close"])
    bursts, own, active, up, down, kb = one(
        r"^=" + core + r" +in [0-9hms.]+ the radio is switched on (\d+) times, (\d+) of them for "
        r"nothing that anybody asked for, and is on for (\d+) s; (\d+) packets up, (\d+) down, (\d+\.\d) KB$", text)
    parts = re.findall(r"^=" + core + r" +-?\d+\.\d s +\d+\.\d s long +(\d+) up +(\d+) down +(\d+) bytes  (.+)$", text, re.M)
    check(num(bursts) == len(parts) and num(own) == sum(p[3].startswith("nothing") for p in parts))
    tx, rx, size = [sum(num(p[i]) for p in parts) for i in range(3)]
    check(tx == num(up) and rx == num(down) and abs(size - num(kb.replace(".", "")) * 100) <= 50)
    ok = verdict == "PASS" and not row["unanswered"] and not any(row[k] for k in COUNTERS if k != "echoed")
    row.update(bursts=len(parts), unmarked_starts=num(own), estimated_active_s=num(active),
               packets_up=tx, packets_down=rx, ip_bytes=size, status="pass" if ok else "failed")
    return row


def main(args):
    if not args:
        print("Usage: python3 -B collect_radio.py GROUP [GROUP ...]", file=sys.stderr)
        return 2
    rows = []
    for group, folder in enumerate(args, 1):
        selected = []
        for core, protocol in PAIRS:
            try:
                file = Path(folder) / "out" / (core + "-" + protocol + ".log")
                selected.append(collect(group, core, protocol, file.read_text(encoding="utf-8")))
            except (ValueError, KeyError, OSError, IndexError):
                print("Missing or inconsistent case:", group, core, protocol, file=sys.stderr)
                return 2
        if len({(r["mode"], r["window_s"], r["elapsed_ms"] is None) for r in selected}) != 1:
            print("Mixed test modes or instrumentation in group", group, file=sys.stderr)
            return 2
        rows.extend(selected)
    writer = csv.DictWriter(sys.stdout, fieldnames=list(rows[0]), lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
    return int(any(row["status"] != "pass" for row in rows))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
