"""Replay the two original defects with the 17:32 test sources and a frozen capacity control."""
from pathlib import Path
from collections import Counter
import tempfile,subprocess,os,json,sys
here=Path(__file__).resolve().parent
root=Path(sys.argv[1]).resolve()
module=root/'core/mini-box'
env=dict(os.environ,GOWORK='off',GOPROXY='off',GOSUMDB='off',GOTOOLCHAIN='local',GOENV='off',PYTHONDONTWRITEBYTECODE='1')
failed=False
with tempfile.TemporaryDirectory() as scratch:
    temp=Path(scratch)
    overlay=temp/'overlay.json'
    files=[here/n for n in ('exit_cache_order_test.go','cache_transition_test.go','observed_capacity_test.go')]
    overlay.write_text(json.dumps({'Replace':{str(module/('zz_'+p.name)):str(p) for p in files}}))
    for pattern,count,want in [('^TestExitCacheOrder$',10,8),('^Test(CacheTransitionObserved|ObserveCachedCapacity)$',5,5)]:
        p=subprocess.run(['go','test','-race','-json','-count='+str(count),'-timeout=30s','-overlay='+str(overlay),'-run',pattern,'.'],cwd=module,env=env,text=True,stdout=subprocess.PIPE)
        stats=Counter()
        for line in p.stdout.splitlines():
            if not line.startswith('{'):continue
            e=json.loads(line)
            t=e.get('Test','')
            if e.get('Action') in ('pass','fail','skip') and ('/' in t or t=='TestObserveCachedCapacity'):
                stats[t,e['Action']]+=1
        if sum(stats.values())!=count*want: print(p.stdout[-900:])
        for (name,action),n in sorted(stats.items()):print(name,action,n)
        failed |= bool(p.returncode or sum(stats.values())!=count*want or any(t!='pass' for (_,t) in stats))
print('Go regression failures found' if failed else 'Go probes passed')
raise SystemExit(int(failed))
