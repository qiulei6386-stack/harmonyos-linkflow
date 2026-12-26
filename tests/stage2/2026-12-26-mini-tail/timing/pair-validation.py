from pathlib import Path as P
import csv,statistics as st
p=P(__file__).resolve().parent
def observations(batch):
 rs=list(csv.DictReader((p/(batch+'.csv')).open()))
 row=next(r for r in rs if r['metric']=='the slowest of twenty, ms')
 return [(float(row['base'+str(i)]),float(row['new'+str(i)])) for i in range(12)]
with (p/'p95-by-pair.csv').open('w') as f:
 w=csv.writer(f,lineterminator='\n')
 w.writerow(['base','batch','pair','p95_base_ms','p95_candidate_ms','delta_ms','delta_pct'])
 for b in ['on','reverse','prior']:
  base='53b9450' if b=='prior' else 'cf5ece5'
  samples=observations(b)
  for i,(a,y) in enumerate(samples):
   w.writerow([base,b,i,a,y,round(y-a,5),round(100*(y/a-1),2)])
  print(b,st.median([a for a,b in samples]),st.median([b for a,b in samples]),sum(y<a for a,y in samples),round(st.median([100*(b/a-1) for a,b in samples]),2))
