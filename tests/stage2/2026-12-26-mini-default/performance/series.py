from pathlib import Path
import sys
eng=Path(sys.argv[1])
f=eng/'core_duel_linux_test.go'
s=f.read_text()
def once(a,b):
    global s
    assert s.count(a)==1
    s=s.replace(a,b)
once('''d.use()
		before := d.cpu()
		_, woken := d.threads()''','''d.use()
        sched:=func()(int64,int64,int){
            files,_:=filepath.Glob(d.proc+"task/*/schedstat")
            var w,n int64
            for _,f:=range files {
                d,_:=os.ReadFile(f)
                a:=strings.Fields(string(d))
                if len(a)!=3 {continue}
                t,_:=strconv.ParseInt(a[1],10,64)
                k,_:=strconv.ParseInt(a[2],10,64)
                w+=t;n+=k
            }
            return w,n,len(files)
        }
        wait0,times0,threads0:=sched()
		before := d.cpu()
		_, woken := d.threads()''')
once('''d.memory("after 400 of them")''','''d.memory("after 400 of them")
        fmt.Print("sorted_ns")
        for _, t:=range times{fmt.Print(" ",int64(t))}
        fmt.Println()''')
once('''d.note("each, ms", middle(times, 0.5))''','''wait1,times1,threads1:=sched()
        fmt.Println("sched",wait1-wait0,times1-times0,threads0,threads1)
        d.note("each, ms", middle(times, 0.5))''')
f.write_text(s)
f=eng/'memory_scenarios_linux_test.go'
s=f.read_text()
once('child.Env = append(os.Environ(), "LINKFLOW_MEMORY_DIR="+dir)', '''child.Env = append(os.Environ(), "LINKFLOW_MEMORY_DIR="+dir)
 if n:=os.Getenv("LINKFLOW_TEST_PROCS");n!=""{
  child.Env=append(child.Env,"GOMAXPROCS="+n)
 }''')
f.write_text(s)
# CPU scheduler control read outside timed region.
once('t.Cleanup(func() { t.Logf("named-routes', 't.Logf("child-procs %s", tell("procs"))\n t.Cleanup(func() { t.Logf("named-routes')
once('case "named-routes":', 'case "procs": answer=strconv.Itoa(runtime.GOMAXPROCS(0))\n case "named-routes":')
f.write_text(s)
f=eng/'core_duel_linux_test.go'
s=f.read_text()
once('''{"page of 40 requests", func(d *duel) {
		d.use()
		before := d.cpu()''','''{"page of 40 requests", func(d *duel) {
        d.use()
        _,pageBefore:=d.threads()
        before := d.cpu()''')
once('''d.note("CPU ms for the page", float64(d.cpu()-before)/1e6/15)''','''d.note("CPU ms for the page", float64(d.cpu()-before)/1e6/15)
        _,pageAfter:=d.threads()
        fmt.Println("page_switch",pageAfter-pageBefore)
        fmt.Print("page_sorted_ns")
        for _, t:=range times{fmt.Print(" ",int64(t))}
        fmt.Println()''')
f.write_text(s)
