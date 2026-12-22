"""Replay on a trusted local checkout with a Go overlay and memory-only data."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

if len(sys.argv) != 4 or sys.argv[3] not in ("before", "after"):
    raise SystemExit("readloop.py CHECKOUT LOCAL_MODFILE before|after")
module = Path(sys.argv[1]).resolve() / "core/linkflow-singbox"
mod = Path(sys.argv[2]).resolve(strict=True)
src = module / "pkg/engine/backend_mini.go"
test = Path(__file__).resolve().with_name("tun_read_test.go")
source = src.read_text()
needle = "n, err := m.tun.Read(packet)"
if source.count(needle) != 1:
    raise SystemExit("unexpected read loop")
expected = 100 if sys.argv[3] == "before" else 14
with tempfile.TemporaryDirectory() as td:
    stub = Path(td, src.name)
    stub.write_text(source.replace(needle, "n, err := miniReplayRead(packet)") +
                    "\nvar miniReplayRead func([]byte) (int,error)\n" +
                    f"const miniReplayExpected = {expected}\n")
    overlay = Path(td, "overlay.json")
    overlay.write_text(json.dumps({"Replace": {
        str(src): str(stub), str(src.with_name("recorded_read_test.go")): str(test)}}))
    env = dict(os.environ, GOPROXY="off", GOWORK="off", GOFLAGS="-mod=readonly",
               GOTELEMETRY="off", GOTOOLCHAIN="local")
    subprocess.run(["go", "test", "-race", "-count=10", "-v",
                    "-tags=singbox,with_gvisor,with_embedded_certificate,with_utls",
                    "-modfile=" + str(mod), "-overlay=" + str(overlay),
                    "-run=^TestRecordedMiniRetry$", "./pkg/engine"],
                   cwd=module, env=env, check=True)
