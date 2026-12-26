from pathlib import Path
import sys,csv,statistics as st
d=Path(sys.argv[1])
n,scenario,*sides=(d/'options').read_text().splitlines()
n=int(n)
scenarios={'short':['requests_in_a_row'],'page':['page_of_40_requests'],'both':['requests_in_a_row','page_of_40_requests']}[scenario]
for k in scenarios:
  recs={}
  for side in sides:
    for i in range(n):
      s=(d/f'{side}-{i}-{k}.log').read_text()
      asks=421 if k.startswith('requests') else 621
      assert s.endswith('PASS\n') and 'SKIP' not in s and 'FAIL' not in s
      assert f'named-routes {asks} 0 0 0\n' in s and f'node-tls full=1 resumed={asks}\n' in s
      vals={line[24:68].strip():float(line.split(' (')[0].split()[-1]) for line in s.splitlines() if line.startswith('='+k.replace('_',' '))}
      if k.startswith('requests'):
        seq=[int(x)/1e6 for x in next(x for x in s.splitlines() if x.startswith('sorted_ns ')).split()[1:]]
        assert len(seq)==400 and seq==sorted(seq)
        assert abs(vals['each, ms']-seq[200])<=0.0051 and abs(vals['the slowest of twenty, ms']-seq[380])<=0.0051
        w,sl,a,b=map(int,next(x for x in s.splitlines() if x.startswith('sched ')).split()[1:])
        vals={'p50_ms':seq[200],'p95_ms':seq[380],'p99_ms':seq[396],'mean_ms':st.mean(seq),'worst5_mean_ms':st.mean(seq[-20:]),'max_ms':seq[-1],
           **{f'slow_ge_{x}ms_pct':sum(t>=x for t in seq)/4 for x in [3,5,8,10,15,20]},
           'cpu_per_req_ms':vals['CPU ms for each'],'switch_per_req':vals['threads woken for each'],'sched_wait_per_req_ms':w/4e8,'time_slices_per_req':sl/400,
           'anon_mib':vals['after 400 of them: anonymous MiB'],'go_mib':vals["after 400 of them: Go's MiB"],'threads_start':a,'threads_end':b}
      elif 'page_sorted_ns ' in s:
        seq=[int(x)/1e6 for x in next(x for x in s.splitlines() if x.startswith('page_sorted_ns ')).split()[1:]]
        assert len(seq)==15 and seq==sorted(seq)
        assert abs(vals['the page, ms']-seq[7])<=0.0051
        sw=int(next(x for x in s.splitlines() if x.startswith('page_switch ')).split()[1])
        vals={'page_p50_ms':seq[7],'page_p90_ms':seq[13],'page_max_ms':seq[-1],'page_mean_ms':st.mean(seq),'page_cpu_ms':vals['CPU ms for the page'],'switch_per_page':sw/15}
      if side.startswith('cpu'):
        expect=int(side.split('_')[-1]) if '_' in side else 5
        assert f'child-procs {expect}\n' in s
      recs[side,i]=vals
  with (d/f'{k}-raw.csv').open('w') as out:
    w=csv.writer(out,lineterminator='\n');w.writerow(['variant','round',*vals])
    for (v,i),row in recs.items(): w.writerow([v,i,*row.values()])
  with (d/f'{k}-summary.csv').open('w') as out:
    w=csv.writer(out,lineterminator='\n');w.writerow(['variant','metric','baseline','new','relative_pct','wins','ties','median_paired_pct','overall_base','overall_new'])
    for key in vals:
      before=[recs[sides[0],r][key] for r in range(n)]
      x=st.median(before)
      for v in sides[1:]:
        now=[recs[v,r][key] for r in range(n)]
        y=st.median(now)
        changes=[100*(b/a-1) for a,b in zip(before,now) if a>0]
        row=[v,key,round(x,5),round(y,5),round(100*(y/x-1),2) if x else '',sum(a>b for a,b in zip(before,now)),sum(a==b for a,b in zip(before,now)),round(st.median(changes),2) if changes else '',round(st.mean(before),6),round(st.mean(now),6)]
        w.writerow(row)
        if key in ['p50_ms','p95_ms','p99_ms','slow_ge_8ms_pct','slow_ge_10ms_pct','cpu_per_req_ms','switch_per_req','sched_wait_per_req_ms'] or k.startswith('page'):print(*row)
