from collections import Counter
from pathlib import Path
import json

if not __debug__:
    raise RuntimeError('Run without -O to enable validation.')
base = Path(__file__).parent
v=json.loads((base/'virtual-pair.json').read_text())
d=json.loads((base/'native.json').read_text())
assert d['source']=='c886b0ee32380d89c4cc8ff75a0dccb4afffe3a5'
assert v['staticInputChecks']==18432 and len(v['tests'])==16 and all(x['unchanged'] for x in v['tests'].values())
assert len(v['steady'])==6
for name,tr in v['steady'].items():
    a,b=tr['original'],tr['candidate']
    if name=='normal':
        assert a==b
    else:
        assert a['first']==568500 and b['first']==268500
        assert len(a['fired'])==5 and len(b['fired'])==4
        assert a['reads']==b['reads']+1
        assert a['snapshots']==b['snapshots']
assert Counter(r['initialDelay']-r['proposedDelay'] for r in v['sweep'].values())=={300000:12,180000:3,0:11}
for at in [269000,275000,330000,500000,568489,568490]:
    x=v['events']['restartAt'+str(at)]
    assert x['original']['mode']=='power_save' and x['candidate']['mode']=='screen_off'
    assert not x['candidate']['pending'] and len(x['original']['pending'])==1
wake=v['events']['wakeAt300000']
assert wake['candidate']['reads']==wake['original']['reads']+2
assert wake['candidate']['snapshots']==wake['original']['snapshots']+1
for k in ['sing','mini']:
    samples=d['costPerTrace'][k]
    assert len(samples)==4 and {(r['early'],r['freeAllowed']) for r in samples}=={(x,y) for x in (True,False) for y in (True,False)}
    for r in samples:
        early=r['early']
        assert r['core']==k and r['active']==1 and not r['timer']
        assert r['beforeWake']==('screen_off' if early else 'power_save')
        assert r['readsInWindow']==(4 if early else 2)
        assert r['forcedFree']==((2 if early else 1) if r['freeAllowed'] else 0)
    assert {r['command']:(r['timer'],r['atStart'],r['afterQuiet']) for r in d['manualQuietTimer'][k]}=={'screen_off_active':(True,1,2),'power_save':(False,0,0)}
    for variant in ['baseline','candidate']:
        rows=d['idleClock'][k][variant]
        assert [item['at'] for item in rows]==[8000,28500,88500,268500]+([568500] if variant=='baseline' else [])
        for i,r in enumerate(rows):
            final=(i==len(rows)-1)
            assert r['variant']==variant and r['core']==k and r['sessionIntact']
            assert r['elapsed']>=r['at']-1
            assert r['statsCalls']==i+1+int(final)
            assert r['quietEvidence']==(variant=='candidate' and final)
            assert r['mode']==('screen_off' if final else 'power_save')
print("Verified the 300 s earlier quiet transition and two counterexamples.")
print("Early idle leaves resumed traffic at screen_off, with higher work on an early wake.")
print("Lab only. Battery benefit has not been established. No app change recommended.")
