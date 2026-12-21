from pathlib import Path
import os,sys,subprocess,tempfile,shutil
here=Path(__file__).resolve().parent
m=Path(sys.argv[1]).resolve()/'core/mini-box'
with tempfile.TemporaryDirectory() as temp:
 p=Path(temp)/'overlay.json'
 shutil.copyfile(here/'independent_test.go',Path(temp)/'independent_test.go')
 subprocess.run([sys.executable,'-B',str(here/'overlay.py'),str(m),temp],check=True)
 raise SystemExit(subprocess.call(['go','test','-race','-count=3','-timeout=35s','-overlay='+str(p),'-run','^(TestIndependentDNS|TestReviewReadDelay)','-v','.'],cwd=m,env=dict(os.environ,GOPROXY='off',GOTOOLCHAIN='local',GOWORK='off',GOSUMDB='off',GOENV='off')))
