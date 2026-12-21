"""Validate sanitized observations. Pass --collect to re-extract after replay."""
import json
import sys
from collections import Counter
from pathlib import Path

if not __debug__:
    raise RuntimeError('This script requires enabled assertions.')
here = Path(__file__).resolve().parent
output = here / 'results.json'
engines = ('sing', 'mini')
variants = ('vision', 'free', 'stationary', 'raw', 'eof')
schedule = [0, 60, 90, 120, 176, 180, 300]


def read_local(name, prefix, passes):
    lines = (here / name).read_text().splitlines()
    if passes:
        assert lines[-1] == 'PASS' and sum(s.startswith('--- PASS') for s in lines) == passes, name
    else:
        assert any('pass 16' in s for s in lines) and any('fail 0' in s for s in lines)
    return [json.loads(s[len(prefix):]) for s in lines if s.startswith(prefix)]


def extract():
    traces = {}
    for variant in variants:
        traces[variant] = {}
        for engine in engines:
            short = variant in ('raw', 'eof')
            rows = read_local(variant+'-'+engine+'.log',
                              'EOF_RESULT ' if variant == 'eof' else 'AB ', 20 if short else 1)
            assert all(x['core'] == engine for x in rows)
            if variant == 'eof':
                assert len(rows) == 20
                assert all(r['native_cleared_without_status'] and r['peer_closed'] and
                           r['stop_ok'] and r['protect_calls'] == 0 for r in rows)
                traces[variant][engine] = {'nativeCleared': len(rows), 'stopped': len(rows)}
                continue
            repeats = 20 if short else 1
            counts = Counter(x['event'] for x in rows)
            assert counts == {'idle': 20 if short else len(schedule), 'restored': repeats*3,
                              'wake': repeats, 'final': repeats}
            for x in rows:
                assert x['protect_calls'] == 0
                if x['event'] == 'final':
                    assert all(x[k] for k in ['fatal_cleared', 'no_spurious_restart', 'explicit_restart',
                                              'stale_callback_ignored', 'stop_ok'])
                else:
                    assert x['running'] and x['tun'] and x['same_session'] and not x['quiet_timer']
                    assert x['tun_bytes'] == x['active'] == 0
                    assert x['mode'] == ('power_save' if x['event'] == 'wake' else 'screen_off')
                    assert (x['mem_limit_mib'], x['go_gc']) == ((32, 30) if x['event'] == 'wake' else (28, 25))
            if short:
                traces[variant][engine] = dict(counts)
            else:
                # A restored event's index denotes an injected handover, not seconds.
                for x in rows:
                    if x['event'] == 'restored':
                        x['cycle'] = x.pop('target_s')
                    if x['event'] == 'wake':
                        x.pop('target_s')
                traces[variant][engine] = rows
    return {'build': 'c886b0ee32380d89c4cc8ff75a0dccb4afffe3a5',
            'platform': 'darwin/arm64 offline Go mock TUN and virtual ArkTS clock',
            'native': traces, 'nativeTimer': {k:read_local('timer-'+k+'.log','TIMER_RESULT ',1) for k in engines}, 'shared': read_local('replay.log', 'LF ', 0)}


def check(data):
    native = data['native']
    for engine in engines:
        for variant in variants[:3]:
            records = native[variant][engine]
            assert len(records) == 12 and all(r['core'] == engine for r in records)
            idle = [x for x in records if x['event'] == 'idle']
            assert [x['target_s'] for x in idle] == schedule
            assert all(x['elapsed_ms'] >= 1000*x['target_s']-1 for x in idle)
            assert [x['event'] for x in records[7:]] == ['restored']*3 + ['wake', 'final']
            for r in records:
                assert r['protect_calls'] == 0
                if r['event'] == 'final':
                    assert all(r[k] for k in ['fatal_cleared', 'no_spurious_restart', 'explicit_restart',
                                              'stale_callback_ignored', 'stop_ok'])
                else:
                    assert r['running'] and r['tun'] and r['same_session'] and not r['quiet_timer']
                    assert r['active'] == r['tun_bytes'] == r['stop_count'] == 0 and r['start_count'] == 1
                    assert r['mode'] == ('power_save' if r['event'] == 'wake' else 'screen_off')
                    assert (r['mem_limit_mib'],r['go_gc']) == ((32,30) if r['event']=='wake' else (28,25))
            if variant != 'vision':
                assert all(x['switches'] == 0 and x['forced_free'] == (2 if variant == 'free' else 0) for x in idle)
            print(engine, variant, 'idle checkpoints', len(idle), 'duration ms', idle[-1]['elapsed_ms'],
                  'no observed TUN traffic, no protector calls, no quiet timer; recovery stages OK')
        assert native['raw'][engine] == {'idle':20, 'restored':60, 'wake':20, 'final':20}
        assert native['eof'][engine] == {'nativeCleared':20, 'stopped':20}
        timers=data['nativeTimer'][engine]
        assert [t['mode'] for t in timers] == ['screen_off_active','screen_off','screen_off']
        assert [t['armed'] for t in timers] == [True,False,False]
        assert [t['generation_delta'] for t in timers] == [0,1,1]
        assert all(t['core']==engine and t['same_tun'] and t['protect_calls']==0 for t in timers)
    common = data['shared']
    power = [r for r in common if r['kind']=='power']
    attach = [r for r in common if r['kind']=='attach']
    expected = {'alreadyIdle':0,'justStopped':8000,'trickle12Bps':568500,'sustainedThenStopped':568500}
    assert len(power)==8 and {(x['lowPower'],x['scenario']) for x in power} == {
        (low,scenario) for low in (True,False) for scenario in expected}
    for x in power:
        assert x['firstIdleAtMs'] == expected[x['scenario']]
        assert x['metricsDelta']==x['snapshotDelta']==x['pendingTimerCount']==0
        assert x['virtualIdleMs']==28_800_000 and x['onWake']==('power_save' if x['lowPower'] else 'normal')
    assert len(attach)==16 and {(x['ageMs'],x['osResult'],x['freshReply']) for x in attach} == {
        (age,os,reply) for age in [5000,181300,306540,28800000] for os,reply in
        [('NO_VPN',False),('VPN_STILL_ACTIVE',False),('UNAVAILABLE',False),('VPN_STILL_ACTIVE',True)]}
    for r in attach:
        assert r['pendingTimerCount']==0 and r['receipt']==r['freshReply']
        assert r['state']==('CONNECTED' if r['freshReply'] else 'DISCONNECTED' if r['osResult']=='NO_VPN' else 'ACTION_REQUIRED')
        if r['osResult']=='NO_VPN':
            assert r['uiIntent']=='NONE' and r['lifecycle']=='DESTROYED' and r['historyEnds']==1
    print('40 raw lifecycles + 40 EOF, virtual power 8, ownership 16 OK')
    print('No HarmonyOS process, real website, or battery was tested.')


if __name__ == '__main__':
    collect = sys.argv[1:] == ['--collect']
    data = extract() if collect else json.loads(output.read_text())
    check(data)
    if collect:
        output.write_text(json.dumps(data, indent=2)+'\n')
