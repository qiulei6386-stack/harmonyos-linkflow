"""Read-only fingerprint of all Go, ETS and test fixtures used for this replay."""
from pathlib import Path
import hashlib
import sys

base = Path(sys.argv[1]).resolve()
paths = [
    *(base / "core/mini-box").rglob("*.go"),
    *(base / "core/linkflow-singbox/pkg").rglob("*.go"),
    *(base / "app/entry/src/main/ets").rglob("*.ets"),
    base / "core/mini-box/go.mod",
    base / "core/linkflow-singbox/go.mod",
    base / "core/linkflow-singbox/go.singbox.mod",
    base / "third_party/sing-box-lock.json",
    base / "tests/stage2/screen_off_transfer.test.mjs",
    base / "tests/stage2/p0_state_cleanup_and_reattach_race.test.mjs",
]
digest = hashlib.sha256()
for path in sorted(paths):
    digest.update(path.relative_to(base).as_posix().encode() + b"\0")
    digest.update(hashlib.sha256(path.read_bytes()).digest())
actual = digest.hexdigest()
if actual != "649e16429afde169ff8aecb79c7da6bd64814a42d0f133d91ef72b7cd6d688b9":
    sys.exit("Unexpected LinkFlow source digest " + actual)
print(len(paths), "LinkFlow source files verified")
