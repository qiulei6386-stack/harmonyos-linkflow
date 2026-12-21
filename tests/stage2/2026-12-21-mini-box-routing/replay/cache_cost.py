from pathlib import Path
import os,sys,subprocess,tempfile,json,re,statistics
here=Path(__file__).resolve().parent
m=Path(sys.argv[1]).resolve()/'core/mini-box'
with tempfile.TemporaryDirectory() as temp:
 p=Path(temp)/'overlay.json'
 p.write_text(json.dumps({'Replace':{str(m/'zz_review_cache_cost_test.go'):str(here/'cache_cost_test.go')}}))
 proc=subprocess.run(['go','test','-count=5','-timeout=60s','-overlay='+str(p),'-run','^$','-cpu=1','-bench=^BenchmarkReviewDNS$','-benchmem','-benchtime=100000x','.'],cwd=m,env=dict(os.environ,GOPROXY='off',GOTOOLCHAIN='local',GOWORK='off',GOSUMDB='off',GOENV='off'),text=True,stdout=subprocess.PIPE)
 rows={}
 for line in proc.stdout.splitlines():
  if not line.startswith('BenchmarkReviewDNS/'):continue
  a=line.split()
  rows.setdefault(a[0].split('/')[1],[]).append([float(a[2]),int(a[4]),int(a[6])])
 if proc.returncode or len(rows)!=3 or any(len(v)!=5 for v in rows.values()):
  print(proc.stdout[-550:],file=sys.stderr)
  raise RuntimeError('unexpected results')
 print(json.dumps({k:{'median_ns':statistics.median(t[0] for t in v),'median_bytes':statistics.median(t[1] for t in v),'median_allocations':statistics.median(t[2] for t in v),'samples':v} for k,v in rows.items()},indent=2))
