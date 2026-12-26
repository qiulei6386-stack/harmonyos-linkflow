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
assert hashlib.sha256(Path('mini-box-uplink.patch').read_bytes()).hexdigest()==meta['hashes']['mini-box-uplink.patch']
route=rows('route-deltas.csv')
assert len(route)==18 and sum(int(x['cases']) for x in route)==4860
assert all(x['exit_changed']==x['late_exit']=='0' for x in route)
assert sum(int(x['missing']) for x in route)==5
stats=json.loads(Path('routing.json').read_bytes())['mini-box']
assert stats['china_node']==5 and stats['abroad_direct']==stats['disclosed']==stats['scored_missing']==0
with zipfile.ZipFile('measurements.zip') as z:
 for folder,name,tag,n in [('duel_up','pilot','uplink',6),('duel_final','comparison','uplinkfinal',12)]:
  data=rows(name+'.csv')
  keys=set()
  for row in data:
   key,metric=row['scenario'],row['metric']
   assert (key,metric) not in keys
   keys.add((key,metric))
   pair=[]
   for version,prefix,col in [('verified','base','baseline'),(tag,'new','candidate')]:
    results=[]
    for i in range(n):
     s=z.read(f'{folder}/{version}-{i}-{key}.log').decode()
     vals={l[24:68].strip():float(l.split(' (')[0].split()[-1]) for l in s.splitlines() if l.startswith('=')}
     assert vals[metric]==float(row[prefix+str(i)]) and s.endswith('PASS\n')
     results.append(vals[metric])
    assert round(statistics.median(results),4)==float(row[col])
    pair.append(results)
   assert int(row['wins'])==sum((x<y if metric.endswith('MiB/s') else x>y) for x,y in zip(*pair))
   a,b=map(statistics.median,pair)
   if a:assert float(row['pct'])==round(100*(b/a-1),2)
  assert len(keys)==16
tests=rows('test-cases.csv')
for label,v in meta['go'].items():
 part=[x for x in tests if x['suite']==label]
 assert v['top_pass']==sum(x['result']=='pass' for x in part)
 assert sorted([x['test'] for x in part if x['result']=='fail'])==sorted([x for x in v['fail'] if '/' not in x])
assert len(rows('idle-final.csv'))==8
print('Verified the manifest, patch digest, scores, top-level outcomes and 108 paired measurement logs.')
