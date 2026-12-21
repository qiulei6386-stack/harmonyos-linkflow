from pathlib import Path
import os,sys,subprocess,tempfile,shutil
here=Path(__file__).resolve().parent
m=Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory() as temp:
 for n in ('check.mjs','parse.go','build.sh'):shutil.copyfile(here/n,Path(temp)/n)
 raise SystemExit(subprocess.call(['node','--disable-warning=ExperimentalWarning',str(Path(temp)/'check.mjs'),str(m)],cwd=m,env=dict(os.environ,GOPROXY='off',GOTOOLCHAIN='local',GOWORK='off',GOSUMDB='off',GOENV='off')))
