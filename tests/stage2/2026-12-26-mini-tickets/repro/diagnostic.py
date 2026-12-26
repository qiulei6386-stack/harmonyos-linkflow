from pathlib import Path
import json,sys
root=Path(sys.argv[1]).resolve()
p=root/'core/linkflow-singbox/pkg/engine/memory_scenarios_linux_test.go'
s=p.read_text()
a='case "named-routes":'
assert s.count(a)==1
s=s.replace(a,'''case "alloc-sample":
			var mem runtime.MemStats
			runtime.ReadMemStats(&mem)
			answer = fmt.Sprintf("%d %d %d", mem.TotalAlloc, mem.Mallocs, mem.NumGC)
		case "named-routes":''')
s+='''
// Diagnostic-only binary. The child is the core, the parent runs both app and node.
func TestNamedAllocDiag(t *testing.T) {
	d := &duel{memoryCore: openMemoryCore(t, "mini-box", duelSites)}
	d.tell("start")
	d.use()
	sample:=func()(b,a,g uint64) {
		if _,err:=fmt.Sscan(d.tell("alloc-sample"),&b,&a,&g);err!=nil { t.Fatal(err) }
		return
	}
	profile:=os.Getenv("LF_ALLOC_PROFILE")
	if profile!="" {
		d.tell("collect")
		d.tell("collect")
		d.tell("heap "+profile+".before")
		d.tell("profile "+profile+".cpu")
	}
	b0,a0,g0:=sample()
	cpu0:=d.cpu()
	for range 400 { d.fetch(12 << 10) }
	cpu:=d.cpu()-cpu0
	b1,a1,g1:=sample()
	if profile!="" {
		d.tell("profile")
		d.tell("collect")
		d.tell("collect")
		d.tell("heap "+profile+".after")
	}
	if d.broken.Load() || b1<=b0 || a1<=a0 { t.Fatal("invalid diagnostic counters") }
	t.Logf("diagnostic requests=400 bytes=%d mallocs=%d gc=%d cpu_us=%d",b1-b0,a1-a0,g1-g0,cpu.Microseconds())
}
'''
target=root/'diag.go'
target.write_text(s)
(root/'diag.json').write_text(json.dumps(dict(Replace={str(p):str(target)})))
