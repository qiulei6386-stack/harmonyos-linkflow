import csv,re,sys
from pathlib import Path
p=Path(sys.argv[1])
n,mode,*sides=(p/'options').read_text().splitlines()
n=int(n)
off=int((p/'offset').read_text())
scenarios={'short':['requests_in_a_row'],'page':['page_of_40_requests'],'both':['requests_in_a_row','page_of_40_requests']}[mode]
def order(r):
 m=len(sides)
 if m==2: return [sides[(off+r+i)%m] for i in range(m)]
 return [sides[(off+r//2+(m-i-1 if r%2 else i))%m] for i in range(m)]
def verify(side,r,scenario,index):
 s=(p/f'{side}-{r}-{scenario}.log').read_text()
 limit={'base':5,'base_one':1,'base_two':2}[side]
 count,cause={'requests_in_a_row':(421,'window'),'page_of_40_requests':(621,'overlap'),'large_rollback':(22,'large')}[scenario]
 end=limit if cause=='window' else 5
 markers=[r'^PASS$',r'child-procs 5$',rf'^trial-begin {limit}$',rf'^trial-end {end} cause={cause} restored=5$',rf'named-routes {count} 0 0 0$',rf'node-tls full=1 resumed={count}$']
 if 'FAIL' in s or 'SKIP' in s or any(len(re.findall(k,s,re.M))!=1 for k in markers):
  raise ValueError(f'failed validation {side} {r} {scenario}')
 return [side,r,scenario,index,5,limit,end,cause,5,count,1,count]
rows=[verify(side,'pre','large_rollback',i) for i,side in enumerate(sides)]
for r in range(n):
 for scenario in scenarios:
  rows.extend(verify(side,r,scenario,i) for i,side in enumerate(order(r)))
with (p/'scheduler.csv').open('w') as out:
 w=csv.writer(out,lineterminator='\n')
 w.writerow('arm round fixture order child_start trial_begin window_end cause restored named_routes full resumed'.split())
 w.writerows(rows)
print('scheduler rollback verified',len(rows))
