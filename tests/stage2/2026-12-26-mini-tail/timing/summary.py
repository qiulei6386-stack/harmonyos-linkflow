"""Compute per-block effect sizes, without mixing raw latencies across batches."""
from pathlib import Path
import csv,statistics as st
p=Path(__file__).resolve().parent
with (p/'schedule-paired.csv').open('w') as f:
 w=csv.writer(f,lineterminator='\n')
 w.writerow(['batch','arm','metric','rounds','wins','baseline_median','trial_median','median_pct_within_pair','min_delta_pct','max_delta_pct'])
 for batch in ('trialB','trialC'):
  root=p/'safe'/batch
  for k,metrics in [('requests_in_a_row',['p50_ms','p95_ms','p99_ms','cpu_per_req_ms','switch_per_req']),('page_of_40_requests',['page_p50_ms','page_p90_ms','page_cpu_ms','switch_per_page'])]:
   rounds=12 if batch=='trialB' else 6
   data=list(csv.DictReader((root/(k+'-raw.csv')).open()))
   assert len(data)==3*rounds
   rows={(r['variant'],int(r['round'])):r for r in data}
   for variant in ('base_two','base_one'):
    for metric in metrics:
     a,b=([float(rows[arm,i][metric]) for i in range(rounds)] for arm in ('base',variant))
     assert min(a)>0
     paired=[100*(y/x-1) for x,y in zip(a,b)]
     w.writerow([batch,variant,metric,rounds,sum(x<0 for x in paired),round(st.median(a),5),round(st.median(b),5),round(st.median(paired),2),round(min(paired),2),round(max(paired),2)])
