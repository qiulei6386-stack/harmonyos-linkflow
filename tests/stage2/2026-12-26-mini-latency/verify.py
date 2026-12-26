"""Check anonymized measurements with only the Python standard library."""
from pathlib import Path
import csv,hashlib,json,statistics,re,zipfile
if not __debug__:raise SystemExit("Run with assertions enabled")
d=Path(__file__).resolve().parent
root=d
first=d/'preliminary'
final=d
def h(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def read(name):
 with (d/name).open(encoding='utf-8') as fd:return list(csv.DictReader(fd))
listed={}
for row in (d/'SHA256SUMS').read_text().splitlines():
 digest,name=row.split('  ')
 assert (d/name).resolve().is_relative_to(d) and name not in listed and h(d/name)==digest,name
 listed[name]=digest
for d in [first,final]:
 meta=json.loads((d/'validation.json').read_text())
 assert meta['base']=='8b3cf90be8ad4535ef807a5d4a510df788831f95'
 assert meta['hashes']['mini-latency-sleep.patch']==listed[str((d/'mini-latency-sleep.patch').relative_to(root))]
 assert (d/'mini-latency-sleep.patch').read_text().count('diff --git ')==11
 assert meta['app']['pass']==meta['app']['tests']==2075 and meta['applied_to_clean_tree'] and meta['hap_unsigned_library_matched']
 tests=read('test-cases.csv')
 for key,e in meta['go'].items():
  grp=[x for x in tests if x['suite']==key]
  assert not e['fail'] and e['top_pass']==sum(x['result']=='pass' for x in grp)
  assert sorted(e['skip'])==sorted(x['test'] for x in grp if x['result']=='skip')
assert meta['go']['cancel-race']['pass']==100
assert meta['go']['mini-race']['pass']==meta['go']['mini-regular']['pass']==844
d=first
meta=json.loads((d/'validation.json').read_text())
assert len(read('linux-tcp.csv'))==meta['linux_tcp_incl_children']
routes=read('route-deltas.csv')
assert sum(int(r['cases']) for r in routes)==4860
for key,total in [('exit_changed',0),('home_lookup_changed',0),('node_lookup_changed',2)]:
 assert sum(int(r[key]) for r in routes)==total
dns=read('dns-repeat.csv')
assert len(dns)==8 and all(r['exit_changes']==r['home_changes']=='0' and r['home_queries']=='260' for r in dns)
assert all(r['case_a_node']==r['case_b_node']=='2' for r in dns[2:])
for side in ['finaldown','latency26']:
 assert statistics.median(int(r['node_queries']) for r in dns[2:] if r['version']==side)==1078
for r in read('regional.csv'):
 assert float(r['median_ns'])==statistics.median(float(r['ns_'+str(i)]) for i in range(1,6))
 assert r['bytes_op']==r['allocs_op']=='0'
steps=read('session_steps.csv')
assert len(steps)==6
for r in steps:
 vals=[int(r[key]) for key in ('initial','push_1','push_2','wake')]
 assert vals==([1,2,3,4] if r['phase']=='loop-before' else [1,2,2,3])
window=read('quic_windows.csv')
assert len(window)==2 and all(r['first_sleep']==r['second_sleep']=='0' for r in window)
clock=read('sing_summary.csv')
assert sum(int(x['pass']) for x in clock if x['evidence']=='locked-crossing-race')==1000
assert sum(int(x['fail']) for x in clock if x['evidence']=='locked-before-race')==50
for d in (first,final):
 early=d==first
 meta=json.loads((d/'validation.json').read_text())
 for k in ['mini','sing']:
  sums=read(k+'-idle-summary.csv')
  assert len(sums)==4
  for r in sums:
   v=r['version']
   assert r['binary_sha256']==meta['hashes']['baseline.test' if v=='finaldown' else 'final.test']
   intervals=[x for x in read(k+'-idle-periods.csv') if x['version']==v and x['protocol']==r['protocol']]
   assert int(r['bursts'])==len(intervals) and int(r['window_s'])==240
   for key in ['packets_up','packets_down','ip_bytes']:
    assert sum(int(x[key]) for x in intervals)==int(r[key])
 with zipfile.ZipFile(d/'measurements.zip') as z:
  assert len(set(z.namelist()))==len(z.namelist())==(144 if early else 160)
  def raw(path,count):
   data=z.read(path).decode()
   assert data.endswith('PASS\n') and f'named-routes {count} 0 0 0' in data
   return data
  samples=read('allocs.csv')
  assert len(samples)==(24 if early else 16)
  for r in samples:
   v,t,i=r['version'],r['tickets'],r['round']
   s=raw(f'alloc/{v}-{t}-stats-{i}.log',421)
   assert f"requests=400 bytes={r['bytes']} mallocs={r['allocs']} gc={r['gc']} cpu_us={r['cpu_us']}" in s
   for key in ('bytes','allocs','cpu_us'):
    assert float(r[key+'_per_op'])==int(r[key])/400
  metrics={}
  for trial in (['plain','repeat','tickets'] if early else ['plain','tickets','reverse','reverse-on']):
   for r in read(trial+'.csv'):
    sc,key=r['scenario'],r['metric']
    a,b=([float(r[tag+str(i)]) for i in range(12)] for tag in ['base','new'])
    metrics[trial,sc,key]=(a,b)
    for side,vs in [('before',a),('after',b)]:
     for i,v in enumerate(vs):
      text=raw(f'{trial}/{side}-{i}-{sc}.log',421 if sc=='requests_in_a_row' else 621)
      values={l[24:68].strip():float(l.split(' (')[0].split()[-1]) for l in text.splitlines() if l.startswith('='+sc.replace('_',' '))}
      assert values[key]==v
    assert sum(x>y for x,y in zip(a,b))==int(r['wins'])
  for row in read('paired.csv'):
   parts={'off':['plain','reverse'],'off-reverse':['reverse'],'on-first':['tickets'],'on-reverse':['reverse-on'],'off-first':['plain'],'off-repeat':['repeat'],'off-all':['plain','repeat'],'on':(['tickets'] if early else ['tickets','reverse-on'])}[row['group']]
   a,b=([v for p in parts for v in metrics[p,row['scenario'],row['metric']][k]] for k in range(2))
   assert len(a)==len(b)==int(row['n'])
   m=statistics.median
   assert round(m(a),5)==float(row['old']) and round(m(b),5)==float(row['new'])
   assert round(100*(m(b)/m(a)-1),2)==float(row['pct'])
   assert round(m(100*(y/x-1) for x,y in zip(a,b)),2)==float(row['paired_median_pct'])
   assert sum(y<x for x,y in zip(a,b))==int(row['wins'])
d=final
initial=read('loaded-run.csv')
assert len(initial)==8 and sum(x['result']=='counter-anomaly' for x in initial)==4
assert sum(x['result']=='dial-timeout' and x['stage'].startswith('warmup-') for x in initial)==2
assert all(int(r['first_sleep_packets'])==int(r['second_sleep_packets'])==0 for r in read('lock-windows.csv'))
assert all(r['exit_before']==r['exit_final'] and r['home_before']==r['home_final'] for r in read('queries.csv'))
print("Verified two source trees, test outcomes, route deltas, 16 idle windows plus the separate load run, 304 logs and paired measurements.")
import runpy
check=runpy.run_path(str(root/'check-radio.py'))['check']
d=final
routes=read('route-deltas.csv')
assert tuple(sum(int(x[k]) for x in routes) for k in ('cases','exit_changed','home_lookup_changed','node_lookup_changed'))==(4860,0,0,3)
assert len(read('queries.csv'))==3
with zipfile.ZipFile(root/'radio-windows.zip') as z:
 assert len(set(z.namelist()))==len(z.namelist())==24
 for path in z.namelist():
  group,core,filename=path.split('/')
  version,proto=filename[:-4].split('-')
  s=z.read(path).decode()
  k,status,lost,late=check(s)
  assert k==core
  if group=='loaded':
   r,=[row for row in initial if (row['core'],row['protocol'],row['side'])==(core,proto,version)]
   assert status==('incomplete' if r['result']=='dial-timeout' else r['result'])
   assert (lost,late)==tuple(int(r[i]) if r[i] else None for i in ['lost','late'])
  else:
   assert group in ('preliminary','retest')
   d=first if group=='preliminary' else final
   r,=[row for row in read(core.split('-')[0]+'-idle-summary.csv') if (row['core'],row['protocol'],row['version'])==(core,proto,version)]
   assert status in ('clean','counter-anomaly')
   assert (lost,late)==(int(r['waiting_connections_lost']),int(r['messages_late_5s']))
  if status!='incomplete':
   assert sum(map(int,re.findall(r'(\d+) bytes  ',s)))==int(r['ip_bytes'])
print('Checked counters and completion for all 24 radio logs, including warmup failures and late replies.')
