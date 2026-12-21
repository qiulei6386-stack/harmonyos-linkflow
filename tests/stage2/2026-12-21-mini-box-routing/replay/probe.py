from pathlib import Path
import os,sys,subprocess,tempfile,json,re,collections
src=Path(sys.argv[1]).resolve()/'core/mini-box'
here=Path(__file__).resolve().parent
with tempfile.TemporaryDirectory() as td:
 d=Path(td)
 f=src/'dns_cache.go'
 s=f.read_text()
 pattern=r'(?m)^(\s*)(c\.entries\[key\]\s*=\s*cachedAnswer\{)'
 r,n=re.subn(pattern,r'\1reviewCacheWrites.Add(1)\n\1\2',s)
 assert n==1,'Review the map assignment before measuring writes'
 (d/'dns_cache.go').write_text(r+'\nvar reviewCacheWrites atomic.Uint64\n' if '"sync/atomic"' in s else r.replace('import (','import (\n "sync/atomic"')+'\nvar reviewCacheWrites atomic.Uint64\n')
 test=(here/'batch_writes_test.go').read_text().replace('"sync/atomic"','').replace('var reviewCacheWrites atomic.Uint64','')
 (d/'test.go').write_text(test)
 o=d/'overlay.json'
 o.write_text(json.dumps({'Replace':{str(f):str(d/'dns_cache.go'),str(src/'zz_batch_writes_test.go'):str(d/'test.go')}}))
 p=subprocess.run(['go','test','-race','-count=5','-timeout=45s','-overlay='+str(o),'-run','^TestReviewBatchWrites$','-v','.'],cwd=src,env=dict(os.environ,GOPROXY='off',GOTOOLCHAIN='local',GOWORK='off',GOSUMDB='off'),text=True,capture_output=True)
 print(p.stderr[:600])
 rows=collections.Counter(re.findall('clients=.*',p.stdout))
 for row,count in rows.items():print(count,row)
 if sum(rows.values())!=20:print(p.stdout[-640:]);raise SystemExit(2)
 raise SystemExit(p.returncode)
