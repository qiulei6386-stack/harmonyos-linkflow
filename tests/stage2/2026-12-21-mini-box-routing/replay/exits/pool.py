from pathlib import Path
import os,sys,subprocess,tempfile,shutil
here=Path(__file__).resolve().parent
m=Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory() as temp:
 for n in ('parse.go','build.sh'):shutil.copyfile(here/n,Path(temp)/n)
 probe=(here/'check.mjs').read_text()
 probe=probe[:probe.index('for (const n of [8,9,10])')]
 probe=probe.replace("const all = Array.from({length:11}","let all = Array.from({length:100}").replace("20 + 35*i","20 + 5*i").replace("function run(count)", "function run(count,rank)").replace("profileId:all[i+1].profile.profileId","profileId:all[i+rank-1].profile.profileId").replace("['N01','N02']","['N01','N'+String(rank).padStart(2,'0')]").replace("'N11'","all.at(-1).meta.profileId").replace("count === 9 ? 'N02'","count === 9 ? 'N'+String(rank).padStart(2,'0')").replace("const row = {bindings:count","const row = {pool:all.length,rank,bindings:count")
 probe += """
const hundred=all.slice();
for(const n of [30,100]){
 all=hundred.slice(0,n);
 for(const rank of [2,8,9,15])run(9,rank);
}
"""
 f=Path(temp)/'probe.mjs';f.write_text(probe)
 raise SystemExit(subprocess.call(['node','--disable-warning=ExperimentalWarning',str(f),str(m)],cwd=m,env=dict(os.environ,GOPROXY='off',GOTOOLCHAIN='local',GOWORK='off',GOSUMDB='off',GOENV='off')))
