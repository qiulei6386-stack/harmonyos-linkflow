from pathlib import Path
import statistics as st, csv, sys
d=Path(sys.argv[1])
rounds=int(sys.argv[2])
with (d/'results.csv').open('w') as f:
    w=csv.writer(f,lineterminator='\n')
    w.writerow(['scenario','metric','baseline','candidate','pct','wins']+[k+str(i) for k in ['base','new'] for i in range(rounds)])
    for scenario,n in [('requests_in_a_row',421),('page_of_40_requests',621)]:
        if (sys.argv[3]=='page' and n==421) or (sys.argv[3]=='short' and n==621):continue
        data={}
        for side in ('before','after'):
            for i in range(rounds):
                s=(d/f'{side}-{i}-{scenario}.log').read_text()
                assert s.endswith('PASS\n') and 'SKIP' not in s and 'FAIL' not in s
                assert f'named-routes {n} 0 0 0\n' in s
                vals={line[24:68].strip():float(line.split(' (')[0].split()[-1]) for line in s.splitlines() if line.startswith('='+scenario.replace('_',' '))}
                assert vals
                for k,v in vals.items(): data.setdefault(k,{}).setdefault(side,[]).append(v)
        for k,m in data.items():
            a,b=m['before'],m['after']
            assert len(a)==len(b)==rounds
            old,new=st.median(a),st.median(b)
            row=[scenario,k,round(old,4),round(new,4),round(100*(new/old-1),2) if old else '',sum(x>y for x,y in zip(a,b))]
            print(*row)
            w.writerow([*row,*a,*b])
