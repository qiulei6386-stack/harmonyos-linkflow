from pathlib import Path
import csv
base=Path(__file__).resolve().parent
def rows(file):
    with (base / (file+'.csv')).open(encoding="utf-8-sig",newline='') as f:
        return list(csv.DictReader(f))
def delta(group,field):
    if not group[0].get(field) or not group[-1].get(field):
        return None
    return int(group[-1][field])-int(group[0][field])
allrows=sorted([r for file in ('background','browser','resources','system') for r in rows(file)],key=lambda r:int(r['seq']))
assert [int(r['seq']) for r in allrows]==list(range(1,len(allrows)+1))
def group(label,core=None):
    return [r for r in allrows if r['event']==label and (not core or r['core']==core)]
def yes(r,names):
    return all(r.get(key)=='True' for key in names.split())
print('Rows',len(allrows))
for k in ['sing','mini']:
    checks=[r for r in allrows if r['core']==k and r.get('sampleAgeMs')]
    for r in checks:
        assert yes(r,'profileSame exactListAndCount activeReceipt receiptAndScopeMatched policyMatched usable')
        assert r['miniCounters']==str(k=='mini')
    print(k,'verified samples',len(checks))
    q=group('decoded-body',k)
    for r in q:
        request=allrows[int(r['requestSeq'])-1]
        assert request['site']=='bodycheck' and request['core']==k
        assert yes(r,'responseMatchedAndTraffic') == (yes(request,'usable body') and int(request['rx'] or 0)>0 and int(request['tx'] or 0)>0)
    print('body-checks',[(allrows[int(r['requestSeq'])-1]['event'],r['responseMatchedAndTraffic']) for r in q])
    for tag in ['lit-idle','sleep']:
        a=group(tag,k)
        if not a: continue
        print(tag,'samples (s)',[int(r['seconds']) for r in a])
        print('screens',sorted({r['screen'] for r in a}))
        good=[r for r in a if yes(r,'sameProcess sameSession wifi vpn tun')]
        print('process, tunnel, wifi and session',len(good),'/',len(a))
        if len(good)==len(a):
            print('delta CPU seconds, tunnel bytes in each direction, RSS KiB', [delta(a,v) for v in ['vpnCpuSec','toTunnel','fromTunnel','rssKB']])
        print('last metric snapshot age (s)',a[-1].get('snapshotAgeSec'))
    print('fresh state FD',[(r['event'],r['openFdCount']) for r in checks if yes(r,'fresh_30s')])
for r in group('config-restored'):
    print('wifi, offline, node selection restored',yes(r,'wifi disconnected profileIdsAndSelectionMatch'))
    print('same files',yes(r,'filesIdenticalProfiles filesIdenticalSplit filesIdenticalSettings'))
print('backup cleared',any(yes(r,'temporaryFilesRemoved') for r in group('cleanup')))

def verify_window(core):
    a=group("sleep",core)
    if not a:
        print(core,'no sleep data')
        return
    assert len(group('lock-start',core))==1
    assert len(group('lock-end',core))==1
    onset=int(group('lock-start',core)[0]['seq'])
    end=int(group('lock-end',core)[0]['seq'])
    assert all(onset < int(r["seq"]) < end for r in a)
    assert [int(r['seconds']) for r in a]==sorted(set(int(r['seconds']) for r in a))
    assert all(r['screen']=='SLEEP' for r in a)
    stats=[int(r['openFdCount']) for r in a if yes(r,'fresh_30s') and r['openFdCount']]
    print(core,'recent in-sleep FD only',stats)
    last=group("os-audit-locked-end",core)[-1]
    assert int(last["seq"])>end
    print(core, 'end of sleep process, TUN and route', yes(last,'vpn tun') and int(last['tunInterface'])>0 and int(last['tunRouteRows'])>0)
    print(core,'missing samples',len(group('sleep-missing',core)),'faults',len(group('sleep-incident',core)))
    bucket=[r for r in a if int(r['seconds'])<=301]
    if len(bucket)==9 and int(bucket[-1]['seconds'])>=299 and all(yes(r,'wifi vpn tun sameProcess sameSession') for r in bucket):
        print(core,'first five minutes all 9 samples ok, VPN CPU sec, bytes TO/FROM, RSS KiB change', [delta(bucket,f) for f in ('vpnCpuSec','toTunnel','fromTunnel','rssKB')])
    else:
        print(core,'shorter observation, last sample (s)',a[-1]['seconds'])

if group('lock-start') and len(group('lock-start'))==len(group('lock-end')):
    for k in ['sing','mini']:verify_window(k)
    restores=group('config-restored')
    cleanup=group('cleanup')
    if restores and cleanup and int(restores[-1]['seq'])>int(group('lock-end')[-1]['seq']):
        assert yes(restores[-1],'wifi disconnected profileIdsAndSelectionMatch filesIdenticalSplit filesIdenticalSettings')
        assert int(cleanup[-1]['seq'])>int(restores[-1]['seq']) and yes(cleanup[-1],'temporaryFilesRemoved')
        print('final restore and cleanup verified after last lock')
    else:
        print('no final restore verified yet')

if group('lock-end','mini') and group('lock-end','sing'):
    # Match physical sleep, allow the host sampler one second of scheduling jitter.
    matched=[]
    for target in (0,30,60,90,120,150,180,240,300):
        pair=[]
        for core in ('sing','mini'):
            pts=[r for r in group('sleep',core) if abs(int(r['seconds'])-target)<=1]
            if not pts:break
            pair.append(pts[0])
        if len(pair)!=2:break
        matched.append(pair)
    if matched:
        print('paired points through (s)', [int(row['seconds']) for row in matched[-1]])
        for j,k in enumerate(('sing','mini')):
            points=[pair[j] for pair in matched]
            good=[r for r in points if yes(r,'sameProcess sameSession wifi vpn tun') and r['screen']=='SLEEP']
            print(k,'matched samples',len(good),'/',len(points))
            if len(points)==len(good):
                print(k,'paired CPU (whole sec), bytes to/from, RSS KiB change', [delta(points,v) for v in ('vpnCpuSec','toTunnel','fromTunnel','rssKB')])
                print(k,'leader context switch deltas only (voluntary, involuntary)', [delta(points,v) for v in ('vpnCtxVol','vpnCtxInvol')])
if __name__=='__main__' and (base / 'Report.md').is_file():
    assert len(group('lock-end'))==2
    assert group('config-restored')[-1]['disconnected']=='True'
    assert int(group('cleanup')[-1]['seq'])>int(group('lock-end')[-1]['seq'])
    for k in ('sing','mini'):
        assert len(group('lit-idle',k))==6
        assert group('os-audit-pre-sleep',k)[-1]['tunInterface']=='1'
        assert group('lock-receipt',k)[-1]['usable']=='True'
        for tag in ['lit-before','lit-wake','before-sleep']+(['wake-first'] if k=='sing' else []):
            r=group(tag,k)[-1]
            assert allrows[int(r['seq'])]['responseMatchedAndTraffic']=='True'
    print('All expected browser responses matched. No locked-wake claim for mini.')

    assert len(allrows)==95 and len(group('decoded-body'))==8
    assert len(matched)==8 and [int(r['seconds']) for r in matched[-1]]==[240,240]
    for k,t in [('sing',300),('mini',248)]:
        pts=group('sleep',k)
        assert [int(a['seconds']) for a in pts]==[0,30,60,90,120,150,180,240,t]
        assert all(yes(a,'sameProcess sameSession wifi vpn tun') and a['screen']=='SLEEP' for a in pts)
        assert not group('sleep-incident',k) and not group('sleep-missing',k)
        last=group('os-audit-locked-end',k)[-1]
        assert yes(last,'vpn tun') and int(last['tunInterface'])>0 and int(last['tunRouteRows'])>0
        assert sum(yes(a,'fresh_30s') for a in pts)==1
        assert all(yes(a,'sameProcess sameSession wifi vpn tun') and a['screen']=='AWAKE' for a in group('lit-idle',k))
    assert not group('wake-first','mini')
    assert yes(group('config-restored')[-1], 'filesIdenticalProfiles filesIdenticalSettings filesIdenticalSplit')
    assert yes(allrows[-1], 'wifi disconnected temporaryFilesRemoved verified')
    print('95 records, 8 decoded responses, both sampled sleep windows and final cleanup verified.')
