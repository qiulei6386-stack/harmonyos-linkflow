from pathlib import Path
import os,sys,subprocess,tempfile,json
here=Path(__file__).resolve().parent
m=Path(sys.argv[1]).resolve()/'core/mini-box'
with tempfile.TemporaryDirectory() as temp:
 p=Path(temp)/'overlay.json'
 p.write_text(json.dumps({'Replace':{str(m/'zz_review_handover_test.go'):str(here/'handover_test.go')}}))
 raise SystemExit(subprocess.call(['go','test','-race','-count=3','-timeout=30s','-overlay='+str(p),'-run','^TestReviewRecoveryCycles$','-v','.'],cwd=m,env=dict(os.environ,GOPROXY='off',GOTOOLCHAIN='local',GOWORK='off',GOSUMDB='off',GOENV='off')))
