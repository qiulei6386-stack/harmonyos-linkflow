"""Offline comparison, run with Python 3 from the root of LinkFlow 2b5c7cb. No change to tracked files."""
from pathlib import Path
import subprocess, tempfile, os, json
src=Path('core/linkflow-singbox/pkg/engine/connection_lifecycle_test.go').resolve()
core=src.parents[2]
name='TestSoftResetPreservesHealthyConnectionsAndControllerPublishesLifecycleMetrics'
base=src.read_text()
old='stream.closeOutboundOnly()\n\tstopRes := ctrl.Stop()'
assert base.count(old)==1
with tempfile.TemporaryDirectory() as temp:
 for treatment,body,n in [
   ('preMarkBeforeOutbound','reg.BeginSweep(CloseReasonCoreStop)\n\t'+old,1000),
   ('waitForOutboundFirst','stream.closeOutboundOnly()\n\tstream.waitAllExited(t)\n\tstopRes := ctrl.Stop()',10)
 ]:
  f=Path(temp)/src.name
  f.write_text(base.replace(old,body))
  overlay=Path(temp)/'overlay.json'
  overlay.write_text(json.dumps({'Replace':{str(src):str(f)}}))
  res=subprocess.run(['go','test','-race','-v','-overlay='+str(overlay),'-cpu=2,4','-count='+str(n),'-timeout=80s','-run=^'+name+'$','./pkg/engine'],env=dict(os.environ,GOTOOLCHAIN='local',GOPROXY='off',GOTELEMETRY='off'),cwd=core,text=True,capture_output=True)
  z=res.stdout+res.stderr
  assert z.count('=== RUN   '+name)==n*2, z[-155:]
  print(json.dumps(dict(case=treatment,total=n*2,exitCode=res.returncode,passes=z.count('--- PASS: '+name),failures=z.count('--- FAIL: '+name),normalInsteadOfStop=z.count('expected all 3 closed with core_stop reason, got {ActiveTotal:0 Stream:{Created:1 Closed:1 Active:0 MaxLiveAgeMs:0 ClosedNormal:1'),detectedRace='WARNING: DATA RACE' in z)))
