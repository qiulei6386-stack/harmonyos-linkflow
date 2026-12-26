"""Offline consistency checks on the exported aggregates and source patch. Python 3.9+."""
from pathlib import Path
from statistics import median
import csv, json, hashlib
p=Path(__file__).resolve().parent
def files(n):
    with (p/n).open() as f:
        return list(csv.DictReader(f))
def data(n):
    return json.loads((p/n).read_text())
def sha(f):
    return hashlib.sha256((p/f).read_bytes()).hexdigest()
def total(rows, field):
    return sum(int(x[field]) for x in rows)
assert __debug__, "run without -O"
paths=set()
for line in (p/'SHA256SUMS').read_text().splitlines():
    digest, name = line.split('  ', 1)
    assert '..' not in Path(name).parts and not Path(name).is_absolute()
    assert name not in paths and sha(name)==digest, name
    paths.add(name)
assert sha('mini-tickets.patch')==data('build.json')['sha256_patch']
s=data('suite.json')
assert sum(s[t]['passed'] for t in s if t.startswith('verified-'))==351
assert s['tun-race']['passed']==84 and s['minirace']['passed']==s['miniregular']['passed']==273
assert list(s['confirm-race']['repeats'].values())==[30]*6
sessions=files('sessions.csv')
for batch,n in [('on',12),('repeat',12),('off',6)]:
    a=[d for d in sessions if d['batch']==batch]
    assert len(a)==n*2 and total(a,'requests')==800*n
    for i in range(n):
        pair=[d for d in a if int(d['pair'])==i]
        assert {d['variant'] for d in pair}=={'before','after'}
        for d in pair:
            assert int(d['sequence'])==1+(i+(d['variant']=='after'))%2
            assert int(d['named'])==421 and int(d['kept'])==int(d['undetermined'])==int(d['refused'])==0
            assert (int(d['full']),int(d['resumed']))==((422,0) if batch=='off' else (1,421))
    metrics=files('performance-'+batch+'.csv')
    assert len(metrics)==6
    for row in metrics:
        x,y=([float(row[k+str(i)]) for i in range(n)] for k in ('base','new'))
        assert float(row['baseline'])==round(median(x),4) and float(row['candidate'])==round(median(y),4)
        assert float(row['pct'])==round(100*(median(y)/median(x)-1),2)
        assert int(row['wins'])==sum(a>b for a,b in zip(x,y))
assert len(files('allocations.csv'))==10 and len(files('bench.csv'))==22
d=files('route-deltas.csv')
assert total(d,'cases')==4860 and total(d,'exit_changed')==total(d,'home_lookup_changed')==0
assert total(d,'node_lookup_changed')==3 and total(files('lookup-details.csv'),'node_before')==5 and total(files('lookup-details.csv'),'node_after')==4
assert len(files('runtime.csv'))==60
assert max(float(r['test_total_s']) for r in files('runtime.csv') if r['batch']=='on')==40.24
assert len(files('interruptions.csv'))==2 and all(r['included']=='false' for r in files('interruptions.csv'))
for row in files('paired-summary.csv'):
    metrics=files('performance-'+row['batch']+'.csv')
    item,=[x for x in metrics if x['metric']==row['metric']]
    effects=[100*(float(item['new'+str(i)])/float(item['base'+str(i)])-1) for i in range(int(row['pairs']))]
    assert int(row['win'])==sum(x<0 for x in effects)
    assert int(row['loss'])==sum(x>0 for x in effects)
    assert float(row['median_within_pair_pct'])==round(median(effects),2)
burst=files('burst.csv')
assert len(burst)==8 and total(burst,'total')==4800 and total(burst,'resumed')==4968
assert all((x['full'],x['named'],x['parallel'])==('1','621','40') for x in burst)
assert len(files('performance-burst.csv'))==2
m=data('routing.json')['mini-box']
assert (m['china_direct'],m['abroad_node'],m['wrong'],m['disclosed'])==(296,472,5,0)
a=files('locks.csv')
assert len(a)==12 and total(a,'attempted')==total(a,'echoed')==156
assert all(r['status']=='pass' and int(r['redials'])==0 and int(r['elapsed_ms'])==int(r['window_s'])*1000+int(r['overrun_ms']) for r in a)
b=files('delay.csv')
assert len(b)==4 and all(r['status']=='failed' and r['timeout_close']==r['redials']==r['unanswered']=='1' and r['read_loss']==r['write_loss']=='0' for r in b)
c=files('delay-events.csv')
for row in b:
    same=[r for r in c if (r['core'],r['protocol'])==(row['core'],row['protocol'])]
    assert [x['action'] for x in same]==['delayed-local-read','timeout-close','reconnected','echo']
    assert [int(x['generation']) for x in same]==[1,1,2,2]
print('verified',len(paths),'files, 60 paired-run records, 12 regular and 4 deliberately delayed windows')
