from pathlib import Path
import re,statistics as st,sys,csv
d=Path(sys.argv[1]); group={}
with (d/'allocs.csv').open('w') as f:
    w=csv.writer(f,lineterminator='\n')
    w.writerow(['version','tickets','round','bytes','allocs','gc','cpu_us','bytes_per_op','allocs_per_op','cpu_us_per_op'])
    for p in sorted(d.glob('*-stats-*.log')):
        side,ticket,_,r=p.stem.split('-')
        s=p.read_text()
        assert 'named-routes 421 0 0 0' in s and s.endswith('PASS\n')
        b,a,g,u=map(int,re.search(r'diagnostic requests=400 bytes=(\d+) mallocs=(\d+) gc=(\d+) cpu_us=(\d+)',s).groups())
        row=b/400,a/400,u/400
        w.writerow([side,ticket,r,b,a,g,u,*row])
        group.setdefault((side,ticket),[]).append(row)
for k,v in group.items():print(k,len(v),'median B/op, allocs/op, cpu_us/op:',*[round(st.median(q),3) for q in zip(*v)])
