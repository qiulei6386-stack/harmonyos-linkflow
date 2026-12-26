"""Verify the measurements without depending on a phone, build environment or network."""
from pathlib import Path
import csv,hashlib,statistics,json,zipfile,os
root=Path(__file__).resolve().parent
os.chdir(root)
for line in Path('SHA256SUMS').read_text().splitlines():
 digest,name=line.split('  ')
 assert hashlib.sha256(Path(name).read_bytes()).hexdigest()==digest,name
def rows(name):
 with open(name,encoding='utf8') as f:return list(csv.DictReader(f))
meta=json.loads(Path('validation.json').read_text())
assert hashlib.sha256(Path('mini-box-downstream.patch').read_bytes()).hexdigest()==meta['hashes']['mini-box-downstream.patch']
route=rows('route-deltas.csv')
assert len(route)==18 and sum(int(x['cases']) for x in route)==4860
assert all(x['exit_changed']==x['late_exit']=='0' for x in route)
assert sum(int(x['missing']) for x in route)==5
stats=json.loads(Path('routing.json').read_bytes())['mini-box']
assert stats['china_node']==5 and stats['abroad_direct']==stats['disclosed']==stats['scored_missing']==0
with zipfile.ZipFile('measurements.zip') as z:
 for folder,name,tag,n in [('global','comparison','finaldown',12),('named','named','after',12),('repeat','repeat','after',12),('isolate','isolate','after',12)]:
  data=rows(name+'.csv')
  keys=set()
  for row in data:
   key,metric=row['scenario'],row['metric']
   assert (key,metric) not in keys
   keys.add((key,metric))
   pair=[]
   for version,prefix,col in [('before' if folder!='global' else 'uplinkfinal','base','baseline'),(tag,'new','candidate')]:
    results=[]
    for i in range(n):
     s=z.read(f'{folder}/{version}-{i}-{key}.log').decode()
     vals={l[24:68].strip():float(l.split(' (')[0].split()[-1]) for l in s.splitlines() if l.startswith('=')}
     assert vals[metric]==float(row[prefix+str(i)]) and s.endswith('PASS\n')
     if folder!='global':
      n0={'requests_in_a_row':421,'page_of_40_requests':621}[key]
      assert f'named-routes {n0} 0 0 0' in s
     results.append(vals[metric])
    assert round(statistics.median(results),4)==float(row[col])
    pair.append(results)
   assert int(row['wins'])==sum((x<y if metric.endswith('MiB/s') else x>y) for x,y in zip(*pair))
   a,b=map(statistics.median,pair)
   if a:assert float(row['pct'])==round(100*(b/a-1),2)
  assert len(keys)==(18 if folder=="global" else 8)
tests=rows('test-cases.csv')
for label,v in meta['go'].items():
 part=[x for x in tests if x['suite']==label]
 assert v['top_pass']==sum(x['result']=='pass' for x in part)
 assert sorted([x['test'] for x in part if x['result']=='fail'])==sorted([x for x in v['fail'] if '/' not in x])
assert meta['app']['pass']==meta['app']['tests']==2075
assert meta['go']['sing-quic-retry-x2']['top_pass']==2
assert meta['go']['engine-race']['top_pass']==343
assert meta['go']['engine-race']['fail']==['TestSleepingSingBoxLetsTheQUICSessionGo/hysteria2','TestSleepingSingBoxLetsTheQUICSessionGo']
assert len(rows('idle-final.csv'))==8
assert all(x['home_lookup_changed']=='0' for x in route)
for row in rows("record-writes.csv"):
 assert int(row["bytes"])==196608 and int(row["writes"])=={"previous":24,"candidate":13}[row["test"]]
for row in rows('request-writes.csv'):
 assert int(row['client_socket_writes_incl_handshake'])==(4 if row['case'] in ('ordinary','large') else 3)
assert len(rows('request-writes.csv'))==len(rows('record-writes.csv'))==40
assert len(rows("unlock.csv"))==21
assert all(r["early_callbacks"]=="0" and r["packets_due"]=="1" for r in rows("unlock.csv") if r["variant"]=="candidate-asserted")
assert all(int(r["waiting_connections_lost"])==int(r["messages_late_5s"])==0 for r in rows("idle-final.csv") if r["core"]=="mini-box")
print('Verified the manifest, patch digest, scores, top-level outcomes and 240 paired measurement logs.')
for v,key in [('uplinkfinal','baseline.test'),('finaldown','final.test')]:
 row,=[r for r in rows('idle-pair.csv') if r['version']==v]
 assert row['binary_sha256']==meta['hashes'][key]
 periods=[r for r in rows('idle-periods.csv') if r['version']==v]
 for k in ('packets_up','packets_down','ip_bytes'):
  assert sum(int(p[k]) for p in periods)==int(row[k])
 assert len(periods)==int(row['bursts'])
all_pairs=rows('pair-spread.csv')
for mode,fn in [('全局','comparison.csv'),('智能','named.csv')]:
 for row in rows(fn):
  k=row['metric']
  sc=row['scenario']
  record,=[x for x in all_pairs if x['mode']==mode and x['scenario']==sc and x['metric']==k]
  delta=[round(100*(float(row['new'+str(i)])/float(row['base'+str(i)])-1),2) for i in range(12)]
  assert all(float(record['paired_pct_'+str(i)])==v for i,v in enumerate(delta))
  assert round(statistics.median(delta),2)==float(record['median_pct'])
print('Verified paired percentage changes and both synchronized Hysteria2 windows.')
for total in rows("named-24.csv"):
 items=[next(r for r in rows(name) if (r['scenario'],r['metric'])==(total['scenario'],total['metric'])) for name in ('named.csv','repeat.csv')]
 a,b=([float(r[p+str(i)]) for r in items for i in range(12)] for p in ('base','new'))
 assert round(statistics.median(a),4)==float(total['baseline'])
 assert round(statistics.median(b),4)==float(total['candidate'])
 assert sum(i>j for i,j in zip(a,b))==int(total['wins'])
 assert round(statistics.median(100*(j/i-1) for i,j in zip(a,b)),2)==float(total['median_paired_pct'])
print('Verified all 24 named comparisons.')
