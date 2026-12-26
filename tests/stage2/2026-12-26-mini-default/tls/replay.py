"""Run from core/linkflow-singbox in the patched repository. Uses only loopback."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

base="67a5d893da3d13e6ab85f56ced91adacb71bb5f7"
target=Path.cwd()/"pkg/engine"
assets=Path(__file__).resolve().parent
env=dict(os.environ, GOPROXY="off", GOWORK="off", GOSUMDB="off", GOMAXPROCS="3")
go=["go","test","-tags","singbox,with_gvisor,with_quic,with_utls,with_embedded_certificate","-timeout","30s"]
if os.environ.get("HOST_MOD"):
    go.append("-modfile="+os.environ["HOST_MOD"])

with tempfile.TemporaryDirectory() as tmpdir:
    tmp=Path(tmpdir)
    def overlay(name, files):
        path=tmp/(name+".json")
        path.write_text(json.dumps({"Replace":{str(target/file):str(source) for file,source in files.items()}}))
        return ["-overlay",str(path)]
    legacy={}
    for file in ("memory_scenarios_linux_test.go","mini_transport_interop_test.go","tcp_lost_connection_test.go"):
        source=subprocess.check_output(["git","show",base+":core/linkflow-singbox/pkg/engine/"+file])
        (tmp/file).write_bytes(source)
        legacy[file]=tmp/file
    file="mini_ticket_scope_test.go"
    test=(target/file).read_text()
    enable="enabled := side().acceptWithTickets(v, true)"
    assert test.count(enable)==1
    (tmp/file).write_text(test.replace(enable,"transportTickets = true\n\tdefer func(){transportTickets=false}()\n\tenabled := side().accept(v)"))
    legacy[file]=tmp/file
    scope=["-run","^TestMiniTicketScope$","./pkg/engine"]
    before=subprocess.run(go+overlay("pre",legacy)+["-count=3"]+scope, env=env, stdout=subprocess.PIPE, text=True)
    print(before.stdout)
    if before.returncode!=1 or before.stdout.count("resumed=true want=false error=<nil>")!=3:
        raise SystemExit("Expected exactly three old-policy leaks")
    subprocess.run(go+["-count=10","-race"]+scope, env=env,check=True)
    probe=tmp/"probe.go"
    probe.write_bytes((assets/"probe.go.txt").read_bytes())
    bench=overlay("cost",{"mini_ticket_cost_test.go":probe})
    subprocess.run(go+bench+["-count=5","-v","-run","^TestTicketLocalCost$","-bench","^BenchmarkTicketCache$","-benchtime=120ms","./pkg/engine"],env=env,check=True)
