"""Recheck only the four sanitized CSVs. Python 3, no network or device access."""
from pathlib import Path
import csv
from collections import Counter

if not __debug__:
    raise RuntimeError("Run without -O")
base = Path(__file__).resolve().parent
rows = []
for name in ("resources", "background", "system", "browser"):
    with (base / (name + ".csv")).open(encoding="utf-8-sig", newline="") as stream:
        rows.extend(csv.DictReader(stream))
rows.sort(key=lambda r: int(r["seq"]))
assert [int(r["seq"]) for r in rows] == list(range(1, 368))
assert rows[0]["version"] == "pre-install"
assert rows[157]["event"] == "upgrade2030"
assert {r["version"] for r in rows[1:157]} == {"53de3a3"}
assert {r["version"] for r in rows[157:]} == {"af08938-local"}


def event(records, name):
    return [r for r in records if r["event"] == name]


def one(records, name):
    r, = event(records, name)
    return r


def yes(row, fields):
    assert all(row[k] == "True" for k in fields.split()), (row["seq"], fields)


def no(row, fields):
    assert all(row[k] == "False" for k in fields.split()), (row["seq"], fields)


observed = []
for version, core, fd, count, cpu, traffic in (
        ("53de3a3", "sing", [44, 44, 44, 44], 25, 2, 550991),
        ("53de3a3", "mini", [42, 42, 42, 42], 25, 0, 0),
        ("af08938-local", "sing", [44, 43, 44, 44], 27, 1, 0),
        ("af08938-local", "mini", [42, 42, 42, 42], 32, 1, 0)):
    g = [r for r in rows if (r["version"], r["core"]) == (version, core)]
    receipts = [r for r in g if r.get("sampleAgeMs")]
    assert len(receipts) == count
    for r in receipts:
        yes(r, "usable profileSame receiptAndScopeMatched exactListAndCount policyMatched ipv4 vpn tun")
        no(r, "ipv6")
        assert r["mtu"] == "1400" and r["protectFailure"] == "0"
        assert r["miniCounters"] == str(core == "mini")
        assert -2000 <= float(r["sampleAgeMs"]) <= 11274
    sites = event(g, "public")
    assert len(sites) == 6 and {r["site"] for r in sites} == {
        "google", "youtube", "chatgpt", "baidu", "httpbin", "pconline"}
    for r in sites:
        yes(r, "usable body")
    exits = event(g, "exit-compare")
    assert len(exits) == 2 and {r["site"]: r["same_exit_as_off"] for r in exits} == {
        "pconline": "True", "httpbin": "False"}
    for i in range(1, 4):
        def nth(name):
            r, = [x for x in event(g, name) if int(x["index"]) == i]
            return r
        no(nth("loss"), "net_wifi net_cell")
        yes(nth("loss"), "net_tun")
        yes(nth("wifi-restored"), "net_tun net_wifi sameProcess")
        yes(nth("recovery"), "first sameSession")
        observed.append(float(nth("recovery")["elapsedToObserved"]))
        for tag, site in (("first", "google"), ("domestic", "baidu")):
            r = one(g, f"{tag}-after-{i}")
            assert r["site"] == site
            yes(r, "usable body")
    cool = [one(g, "cool-" + s) for s in ("1-300", "2-300", "3-300", "3-600")]
    assert [int(r["openFdCount"]) for r in cool] == fd
    for r in cool:
        yes(r, "sameSession fresh_30s")
        assert r["activeConnections"] == "0"
    lit = event(g, "lit-idle")
    assert len(lit) == 6 and (lit[0]["seconds"], lit[-1]["seconds"]) == ("0", "1200")
    for r in lit:
        yes(r, "sameProcess sameSession wifi vpn tun")
        assert r["screen"] == "AWAKE"
    def delta(key):
        return int(lit[-1][key]) - int(lit[0][key])
    assert delta("vpnCpuSec") == cpu and delta("toTunnel") + delta("fromTunnel") == traffic
    yes(one(g, "lit-return"), "usable body")
    print(version, core, "receipts", count, "FD", fd, "CPU delta (s)", cpu, "TUN delta (B)", traffic)
assert (min(observed), max(observed)) == (9.84, 11.24)
web = [r for r in rows if r.get("outcome") and r["core"] in ("sing", "mini")]
assert len(web) == 75 and [int(r["seq"]) for r in web if r["usable"] != "True"] == [76, 347]
assert all(r["outcome"] == "no_expected_body" and r["site"] == "google" for r in web if r["usable"] == "False")
decoded = event(rows, "decoded-body")
assert len(decoded) == 12
for r in decoded:
    yes(r, "responseMatchedAndTraffic")
    q = rows[int(r["requestSeq"]) - 1]
    assert q["site"] == "bodycheck" and q["core"] == r["core"]
    yes(q, "body usable")
    assert min(int(q[k]) for k in ("rx", "tx")) > 0
assert Counter(r["core"] for r in decoded) == {"sing": 5, "mini": 7}
stops = event(rows, "observed-stop")
audit = [r for r in rows if r["event"].startswith("os-audit-off-")]
assert len(stops) == len(audit) == len(event(rows, "stop")) == 13
for s, a, t in zip(stops, audit, event(rows, "stop")):
    assert (s["lifecycle"], s["mirror"], s["uiPhase"]) == ("DESTROYED", "DISCONNECTED", "IDLE")
    no(s, "hasTunFd extensionAlive coreRunning receipt")
    no(a, "vpn tun")
    yes(t, "systemOff uiOff")
    assert a["tunRouteRows"] == "0"
cold = one(rows, "cold-no-wifi")
no(cold, "uiConnected hasVpn net_wifi net_tun")
yes(cold, "offlineText")
yes(one(rows, "cold-recovery"), "vpn tun wifi usable")
yes(one(rows, "cold-check"), "body usable")
start, before, end = event(rows, "sleep")
fault = one(rows, "os-audit-locked-fault")
stale = one(rows, "sleep-incident")
for r, dt in ((before, 60), (fault, 176), (stale, 177), (end, 300)):
    assert int(r["elapsed_s"]) - int(start["elapsed_s"]) == dt
for r in (start, before):
    yes(r, "vpn tun wifi sameProcess")
for r in (fault, stale, end):
    no(r, "vpn tun")
assert fault["tunRouteRows"] == fault["tunInterface"] == "0"
assert stale["snapshotMirror"] == stale["uiMirror"] == "CONNECTED"
assert float(stale["snapshotAgeSec"]) == 181.3 and float(end["snapshotAgeSec"]) == 306.54
for r in (stale, end):
    yes(r, "wifi")
    no(r, "fresh_30s")
assert one(rows, "return-brightness")["readback"] == one(rows, "before")["brightness"]
restore = one(rows, "config-restored")
yes(restore, "wifi disconnected filesIdenticalProfiles filesIdenticalSplit filesIdenticalSettings")
assert restore["timeout"] == one(rows, "before")["screenTimeoutMs"]
yes(one(rows, "cleanup"), "temporaryFilesRemoved")
print("367 rows verified. Lock-screen test FAILED. Last present +60s, absent by +176s.")
